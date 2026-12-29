#define _POSIX_C_SOURCE 200809L
#include <math.h>
#include <sqlite3.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

static int64_t now_us(void) {
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return (int64_t)ts.tv_sec * 1000000LL + (int64_t)(ts.tv_nsec / 1000LL);
}

static void exec_ok(sqlite3 *db, const char *sql) {
  char *err = NULL;
  if (sqlite3_exec(db, sql, NULL, NULL, &err) != SQLITE_OK) {
    fprintf(stderr, "SQLite error: %s\nSQL: %s\n", err ? err : "?", sql);
    sqlite3_free(err);
    exit(1);
  }
}

int main(void) {
  const uint32_t n_nodes = 50000;
  const size_t n_edges = 500000;

  sqlite3 *db = NULL;
  if (sqlite3_open(":memory:", &db) != SQLITE_OK) return 1;
  exec_ok(db, "PRAGMA synchronous=OFF; PRAGMA journal_mode=MEMORY; PRAGMA temp_store=MEMORY;");

  // G1: Load 500k edges + build forward & backward B-tree indexes
  int64_t t0 = now_us();
  exec_ok(db,
      "CREATE TABLE edges(src INTEGER NOT NULL, dst INTEGER NOT NULL, w REAL NOT NULL);"
      "BEGIN;");
  sqlite3_stmt *st = NULL;
  sqlite3_prepare_v2(db, "INSERT INTO edges VALUES(?,?,?)", -1, &st, NULL);
  uint64_t rng = 0x123456789abcdef0ULL;
  for (size_t i = 0; i < n_edges; i++) {
    uint32_t src = (uint32_t)(i % n_nodes);
    rng = rng * 6364136223846793005ULL + 1442695040888963407ULL;
    uint32_t dst = ((rng & 0xFF) < 153)
        ? (uint32_t)(((uint64_t)src + 1 + ((rng >> 16) % 25)) % n_nodes)
        : (uint32_t)((rng >> 24) % n_nodes);
    if (dst == src) dst = (src + 1) % n_nodes;
    double w = (double)(50 + ((rng >> 8) % 51)) / 100.0;
    sqlite3_bind_int(st, 1, (int)src);
    sqlite3_bind_int(st, 2, (int)dst);
    sqlite3_bind_double(st, 3, w);
    sqlite3_step(st);
    sqlite3_reset(st);
  }
  sqlite3_finalize(st);
  exec_ok(db, "COMMIT; CREATE INDEX idx_e_src ON edges(src, dst, w); CREATE INDEX idx_e_dst ON edges(dst, src);");
  int64_t g1_build_us = now_us() - t0;

  // G2: 2,000 2-hop ego expansions (w >= 0.6, max 128)
  int64_t t1 = now_us();
  sqlite3_prepare_v2(db,
      "SELECT DISTINCT dst FROM ("
      "  SELECT e1.dst AS dst FROM edges e1 WHERE e1.src=? AND e1.w>=0.6 "
      "  UNION ALL "
      "  SELECT e2.dst AS dst FROM edges e1 JOIN edges e2 ON e2.src=e1.dst WHERE e1.src=? AND e1.w>=0.6 AND e2.w>=0.6"
      ") LIMIT 128", -1, &st, NULL);
  size_t ego_total = 0;
  for (size_t i = 0; i < 2000; i++) {
    int c = (int)((i * 997) % n_nodes);
    sqlite3_bind_int(st, 1, c);
    sqlite3_bind_int(st, 2, c);
    while (sqlite3_step(st) == SQLITE_ROW) ego_total++;
    sqlite3_reset(st);
  }
  sqlite3_finalize(st);
  if (ego_total == 0) return 2;
  int64_t g2_ego_us = now_us() - t1;

  // G3: 500 Bidirectional BFS shortest paths driven over SQLite indexed lookups (fair comparison!)
  int64_t t2 = now_us();
  sqlite3_stmt *st_out = NULL, *st_in = NULL;
  sqlite3_prepare_v2(db, "SELECT dst FROM edges WHERE src=?", -1, &st_out, NULL);
  sqlite3_prepare_v2(db, "SELECT src FROM edges WHERE dst=?", -1, &st_in, NULL);
  uint32_t *f_vis = malloc(n_nodes * sizeof(uint32_t));
  uint32_t *b_vis = malloc(n_nodes * sizeof(uint32_t));
  memset(f_vis, 0, n_nodes * sizeof(uint32_t));
  memset(b_vis, 0, n_nodes * sizeof(uint32_t));
  uint32_t *fq = malloc(n_nodes * sizeof(uint32_t));
  uint32_t *bq = malloc(n_nodes * sizeof(uint32_t));
  uint32_t *nq = malloc(n_nodes * sizeof(uint32_t));
  size_t paths_found = 0;
  uint32_t gen = 1;
  for (size_t i = 0; i < 500; i++, gen++) {
    uint32_t s = (uint32_t)((i * 1009) % n_nodes);
    uint32_t d = (uint32_t)((i * 2741 + 17) % n_nodes);
    if (s == d) { paths_found++; continue; }
    size_t fl = 0, bl = 0;
    fq[fl++] = s; f_vis[s] = gen;
    bq[bl++] = d; b_vis[d] = gen;
    int found = 0;
    for (int hop = 0; hop < 6 && fl > 0 && bl > 0 && !found; hop++) {
      size_t nl = 0;
      if (fl <= bl) {
        for (size_t k = 0; k < fl && !found; k++) {
          sqlite3_bind_int(st_out, 1, (int)fq[k]);
          while (sqlite3_step(st_out) == SQLITE_ROW) {
            uint32_t nb = (uint32_t)sqlite3_column_int(st_out, 0);
            if (f_vis[nb] == gen) continue;
            f_vis[nb] = gen;
            if (b_vis[nb] == gen) { found = 1; break; }
            nq[nl++] = nb;
          }
          sqlite3_reset(st_out);
        }
        uint32_t *tmp = fq; fq = nq; nq = tmp; fl = nl;
      } else {
        for (size_t k = 0; k < bl && !found; k++) {
          sqlite3_bind_int(st_in, 1, (int)bq[k]);
          while (sqlite3_step(st_in) == SQLITE_ROW) {
            uint32_t nb = (uint32_t)sqlite3_column_int(st_in, 0);
            if (b_vis[nb] == gen) continue;
            b_vis[nb] = gen;
            if (f_vis[nb] == gen) { found = 1; break; }
            nq[nl++] = nb;
          }
          sqlite3_reset(st_in);
        }
        uint32_t *tmp = bq; bq = nq; nq = tmp; bl = nl;
      }
    }
    if (found) paths_found++;
  }
  sqlite3_finalize(st_out);
  sqlite3_finalize(st_in);
  free(f_vis); free(b_vis); free(fq); free(bq); free(nq);
  if (paths_found == 0) return 3;
  int64_t g3_shortest_us = now_us() - t2;

  // G4: PageRank (20 iterations scanning edges table in SQLite)
  int64_t t3 = now_us();
  double *rank = malloc(n_nodes * sizeof(double));
  double *next = malloc(n_nodes * sizeof(double));
  uint32_t *deg = calloc(n_nodes, sizeof(uint32_t));
  sqlite3_prepare_v2(db, "SELECT src, dst FROM edges", -1, &st, NULL);
  while (sqlite3_step(st) == SQLITE_ROW) deg[sqlite3_column_int(st, 0)]++;
  sqlite3_reset(st);
  double inv_n = 1.0 / (double)n_nodes;
  for (uint32_t u = 0; u < n_nodes; u++) rank[u] = inv_n;
  for (int it = 0; it < 20; it++) {
    memset(next, 0, n_nodes * sizeof(double));
    double dang = 0.0;
    for (uint32_t u = 0; u < n_nodes; u++) if (deg[u] == 0) dang += rank[u];
    while (sqlite3_step(st) == SQLITE_ROW) {
      int u = sqlite3_column_int(st, 0);
      int v = sqlite3_column_int(st, 1);
      next[v] += 0.85 * rank[u] / (double)deg[u];
    }
    sqlite3_reset(st);
    double base = (0.15 + 0.85 * dang) * inv_n;
    for (uint32_t u = 0; u < n_nodes; u++) rank[u] = next[u] + base;
  }
  sqlite3_finalize(st);
  free(rank); free(next); free(deg);
  int64_t g4_pagerank_us = now_us() - t3;

  // G6: 500 Adamic-Adar similar-node top-10 queries via SQLite 2-hop join + GROUP BY
  int64_t t6 = now_us();
  sqlite3_prepare_v2(db,
      "SELECT e2.src AS cand, COUNT(DISTINCT e1.dst) AS shared "
      "FROM edges e1 JOIN edges e2 ON e2.dst = e1.dst "
      "WHERE e1.src = ? AND e2.src != ? "
      "GROUP BY e2.src ORDER BY shared DESC LIMIT 10", -1, &st, NULL);
  size_t sim_total = 0;
  for (size_t i = 0; i < 500; i++) {
    int u = (int)((i * 97) % n_nodes);
    sqlite3_bind_int(st, 1, u);
    sqlite3_bind_int(st, 2, u);
    while (sqlite3_step(st) == SQLITE_ROW) sim_total++;
    sqlite3_reset(st);
  }
  sqlite3_finalize(st);
  if (sim_total == 0) return 4;
  int64_t g6_similar_us = now_us() - t6;

  // G8: Job-Finder Columnar Aggregation & Bipartite Projection (20k jobs, 200 co, 64 skills)
  exec_ok(db,
      "CREATE TABLE jobs(id INTEGER PRIMARY KEY, company_id INTEGER, score INTEGER, geo_allowed INTEGER);"
      "CREATE TABLE job_skills(job_id INTEGER, skill_id INTEGER);"
      "BEGIN;");
  sqlite3_stmt *sj = NULL, *ss = NULL;
  sqlite3_prepare_v2(db, "INSERT INTO jobs VALUES(?,?,?,?)", -1, &sj, NULL);
  sqlite3_prepare_v2(db, "INSERT INTO job_skills VALUES(?,?)", -1, &ss, NULL);
  for (int j = 0; j < 20000; j++) {
    sqlite3_bind_int(sj, 1, j);
    sqlite3_bind_int(sj, 2, j % 200);
    sqlite3_bind_int(sj, 3, 40 + (j * 17) % 60);
    sqlite3_bind_int(sj, 4, (j % 4) != 0 ? 1 : 0);
    sqlite3_step(sj); sqlite3_reset(sj);
    int sks[3] = { j % 64, (j * 7 + 3) % 64, (j * 13 + 5) % 64 };
    for (int k = 0; k < 3; k++) {
      sqlite3_bind_int(ss, 1, j);
      sqlite3_bind_int(ss, 2, sks[k]);
      sqlite3_step(ss); sqlite3_reset(ss);
    }
  }
  sqlite3_finalize(sj); sqlite3_finalize(ss);
  exec_ok(db, "COMMIT; CREATE INDEX idx_js_skill ON job_skills(skill_id, job_id); CREATE INDEX idx_js_job ON job_skills(job_id, skill_id);");

  int64_t ta = now_us();
  sqlite3_prepare_v2(db,
      "SELECT js.skill_id, COUNT(*), AVG(j.score), MIN(j.score), MAX(j.score) "
      "FROM job_skills js JOIN jobs j ON j.id = js.job_id "
      "WHERE j.geo_allowed = 1 GROUP BY js.skill_id ORDER BY COUNT(*) DESC", -1, &st, NULL);
  int gcnt = 0;
  while (sqlite3_step(st) == SQLITE_ROW) gcnt++;
  sqlite3_finalize(st);
  if (gcnt != 64) return 5;
  int64_t g8_agg_us = now_us() - ta;

  int64_t tb = now_us();
  sqlite3_prepare_v2(db,
      "SELECT j.company_id, js.skill_id, COUNT(*) AS cnt "
      "FROM jobs j JOIN job_skills js ON js.job_id = j.id "
      "GROUP BY j.company_id, js.skill_id ORDER BY cnt DESC", -1, &st, NULL);
  int pcnt = 0;
  while (sqlite3_step(st) == SQLITE_ROW) pcnt++;
  sqlite3_finalize(st);
  if (pcnt == 0) return 6;
  int64_t g8_proj_us = now_us() - tb;

  sqlite3_close(db);

  printf("BENCH_JSON:{\"engine\":\"sqlite3-c\",\"g1_build_us\":%lld,\"g2_ego_us\":%lld,"
         "\"g3_shortest_us\":%lld,\"g4_pagerank_us\":%lld,\"g6_similar_us\":%lld,"
         "\"g8_agg_us\":%lld,\"g8_proj_us\":%lld}\n",
         (long long)g1_build_us, (long long)g2_ego_us,
         (long long)g3_shortest_us, (long long)g4_pagerank_us, (long long)g6_similar_us,
         (long long)g8_agg_us, (long long)g8_proj_us);
  return 0;
}
