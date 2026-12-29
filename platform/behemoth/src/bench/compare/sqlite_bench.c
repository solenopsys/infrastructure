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

static void die_sql(sqlite3 *db, const char *ctx) {
  fprintf(stderr, "SQLite error (%s): %s\n", ctx, sqlite3_errmsg(db));
  exit(1);
}

static void exec_ok(sqlite3 *db, const char *sql) {
  char *err = NULL;
  if (sqlite3_exec(db, sql, NULL, NULL, &err) != SQLITE_OK) {
    fprintf(stderr, "SQL error: %s\nSQL: %s\n", err ? err : "?", sql);
    sqlite3_free(err);
    exit(1);
  }
}

static uint64_t rng_state = 42;
static float rng_f32(void) {
  rng_state = rng_state * 6364136223846793005ULL + 1442695040888963407ULL;
  return (float)((rng_state >> 40) & 0xFFFFFF) / (float)0xFFFFFF * 2.0f - 1.0f;
}

int main(void) {
  sqlite3 *db = NULL;
  if (sqlite3_open(":memory:", &db) != SQLITE_OK) die_sql(db, "open");
  exec_ok(db, "PRAGMA synchronous=OFF; PRAGMA journal_mode=MEMORY; PRAGMA temp_store=MEMORY;");

  // --- B1: Relational 50k load + 5k point lookups + 200 range scans ---
  int64_t t0 = now_us();
  exec_ok(db,
      "CREATE TABLE clients(id INTEGER PRIMARY KEY, region INTEGER NOT NULL, score INTEGER NOT NULL, name TEXT NOT NULL);"
      "CREATE INDEX idx_reg_score ON clients(region, score);"
      "BEGIN;");
  sqlite3_stmt *st = NULL;
  sqlite3_prepare_v2(db, "INSERT INTO clients VALUES(?,?,?,?)", -1, &st, NULL);
  char namebuf[32];
  for (int i = 0; i < 50000; i++) {
    snprintf(namebuf, sizeof(namebuf), "client-%08d", i);
    sqlite3_bind_int(st, 1, i);
    sqlite3_bind_int(st, 2, i % 20);
    sqlite3_bind_int(st, 3, (i * 37) % 10000);
    sqlite3_bind_text(st, 4, namebuf, -1, SQLITE_TRANSIENT);
    sqlite3_step(st);
    sqlite3_reset(st);
  }
  sqlite3_finalize(st);
  exec_ok(db, "COMMIT;");
  int64_t b1_load_us = now_us() - t0;

  int64_t t1 = now_us();
  sqlite3_prepare_v2(db, "SELECT id, score FROM clients WHERE id=?", -1, &st, NULL);
  int found = 0;
  for (int i = 0; i < 5000; i++) {
    sqlite3_bind_int(st, 1, (i * 9973) % 50000);
    if (sqlite3_step(st) == SQLITE_ROW) found++;
    sqlite3_reset(st);
  }
  sqlite3_finalize(st);
  if (found != 5000) return 2;
  int64_t b1_lookup_us = now_us() - t1;

  int64_t t2 = now_us();
  sqlite3_prepare_v2(db, "SELECT id FROM clients WHERE region=? AND score>=5000 AND score<6000", -1, &st, NULL);
  int range_hits = 0;
  for (int i = 0; i < 200; i++) {
    sqlite3_bind_int(st, 1, i % 20);
    while (sqlite3_step(st) == SQLITE_ROW) range_hits++;
    sqlite3_reset(st);
  }
  sqlite3_finalize(st);
  if (range_hits == 0) return 3;
  int64_t b1_range_us = now_us() - t2;

  // --- B2: Hierarchy Graph 20k nodes (500 ancestors + 50 subtrees via Recursive CTE) ---
  t0 = now_us();
  exec_ok(db,
      "CREATE TABLE nodes(id INTEGER PRIMARY KEY, parent_id INTEGER);"
      "CREATE INDEX idx_parent ON nodes(parent_id);"
      "BEGIN;");
  sqlite3_prepare_v2(db, "INSERT INTO nodes VALUES(?,?)", -1, &st, NULL);
  for (int i = 0; i < 20000; i++) {
    sqlite3_bind_int(st, 1, i);
    if (i == 0) sqlite3_bind_null(st, 2);
    else sqlite3_bind_int(st, 2, (i - 1) / 8);
    sqlite3_step(st);
    sqlite3_reset(st);
  }
  sqlite3_finalize(st);
  exec_ok(db, "COMMIT;");
  int64_t b2_load_us = now_us() - t0;

  t1 = now_us();
  sqlite3_prepare_v2(db,
      "WITH RECURSIVE anc(id, pid, d) AS ("
      "  SELECT id, parent_id, 0 FROM nodes WHERE id=? "
      "  UNION ALL "
      "  SELECT n.id, n.parent_id, a.d+1 FROM nodes n JOIN anc a ON n.id = a.pid WHERE a.d < 64"
      ") SELECT id FROM anc;", -1, &st, NULL);
  int anc_total = 0;
  for (int i = 0; i < 500; i++) {
    sqlite3_bind_int(st, 1, 10000 + (i * 19) % 9999);
    while (sqlite3_step(st) == SQLITE_ROW) anc_total++;
    sqlite3_reset(st);
  }
  sqlite3_finalize(st);
  if (anc_total < 2000) return 4;
  int64_t b2_ancestors_us = now_us() - t1;

  t2 = now_us();
  sqlite3_prepare_v2(db,
      "WITH RECURSIVE sub(id, d) AS ("
      "  SELECT id, 1 FROM nodes WHERE parent_id=? "
      "  UNION ALL "
      "  SELECT n.id, s.d+1 FROM nodes n JOIN sub s ON n.parent_id = s.id WHERE s.d < 64"
      ") SELECT id FROM sub;", -1, &st, NULL);
  int sub_total = 0;
  for (int i = 1; i <= 50; i++) {
    sqlite3_bind_int(st, 1, i);
    while (sqlite3_step(st) == SQLITE_ROW) sub_total++;
    sqlite3_reset(st);
  }
  sqlite3_finalize(st);
  if (sub_total == 0) return 5;
  int64_t b2_subtree_us = now_us() - t2;

  // --- B3: Intervals 50k schedule slots (1k conflicts + 100 freeGaps) ---
  t0 = now_us();
  exec_ok(db,
      "CREATE TABLE slots(id INTEGER PRIMARY KEY, equip_id INTEGER NOT NULL, start_at INTEGER NOT NULL, end_at INTEGER NOT NULL);"
      "CREATE INDEX idx_slot_eq_start ON slots(equip_id, start_at);"
      "BEGIN;");
  sqlite3_prepare_v2(db, "INSERT INTO slots VALUES(?,?,?,?)", -1, &st, NULL);
  for (int i = 0; i < 50000; i++) {
    int eq = i % 100;
    int k = i / 100;
    int s = k * 100 + 10;
    sqlite3_bind_int(st, 1, i);
    sqlite3_bind_int(st, 2, eq);
    sqlite3_bind_int(st, 3, s);
    sqlite3_bind_int(st, 4, s + 60);
    sqlite3_step(st);
    sqlite3_reset(st);
  }
  sqlite3_finalize(st);
  exec_ok(db, "COMMIT;");
  int64_t b3_load_us = now_us() - t0;

  t1 = now_us();
  sqlite3_prepare_v2(db,
      "SELECT id FROM slots WHERE equip_id=? AND start_at<? AND end_at>? LIMIT 1", -1, &st, NULL);
  int conflicts = 0;
  for (int i = 0; i < 1000; i++) {
    int eq = i % 100;
    int pos = (i * 17) % 480;
    int s = pos * 100 + 30;
    sqlite3_bind_int(st, 1, eq);
    sqlite3_bind_int(st, 2, s + 25);
    sqlite3_bind_int(st, 3, s);
    if (sqlite3_step(st) == SQLITE_ROW) conflicts++;
    sqlite3_reset(st);
  }
  sqlite3_finalize(st);
  if (conflicts != 1000) return 6;
  int64_t b3_conflict_us = now_us() - t1;

  t2 = now_us();
  sqlite3_prepare_v2(db,
      "SELECT start_at, end_at FROM slots WHERE equip_id=? AND start_at<10000 AND end_at>0 ORDER BY start_at, end_at", -1, &st, NULL);
  int gaps_total = 0;
  for (int e = 0; e < 100; e++) {
    sqlite3_bind_int(st, 1, e);
    int64_t cursor = 0;
    while (sqlite3_step(st) == SQLITE_ROW) {
      int64_t s = sqlite3_column_int64(st, 0);
      int64_t en = sqlite3_column_int64(st, 1);
      if (s < 0) s = 0;
      if (en > 10000) en = 10000;
      if (s > cursor && s - cursor >= 20) gaps_total++;
      if (en > cursor) cursor = en;
    }
    if (10000 > cursor && 10000 - cursor >= 20) gaps_total++;
    sqlite3_reset(st);
  }
  sqlite3_finalize(st);
  if (gaps_total == 0) return 7;
  int64_t b3_gaps_us = now_us() - t2;

  // --- B4: Telemetry 100k rows (group agg + sliding window + latest per key) ---
  t0 = now_us();
  exec_ok(db,
      "CREATE TABLE tele(device_id INTEGER NOT NULL, ts INTEGER NOT NULL, val REAL NOT NULL, PRIMARY KEY(device_id, ts));"
      "BEGIN;");
  sqlite3_prepare_v2(db, "INSERT INTO tele VALUES(?,?,?)", -1, &st, NULL);
  for (int i = 0; i < 100000; i++) {
    sqlite3_bind_int(st, 1, i % 50);
    sqlite3_bind_int(st, 2, (i / 50) * 10);
    sqlite3_bind_double(st, 3, (double)(20 + (i % 60)));
    sqlite3_step(st);
    sqlite3_reset(st);
  }
  sqlite3_finalize(st);
  exec_ok(db, "COMMIT;");
  int64_t b4_col_load_us = now_us() - t0;

  t1 = now_us();
  sqlite3_prepare_v2(db, "SELECT device_id, COUNT(*), AVG(val), MAX(val) FROM tele GROUP BY device_id", -1, &st, NULL);
  int gcnt = 0;
  while (sqlite3_step(st) == SQLITE_ROW) gcnt++;
  sqlite3_finalize(st);
  if (gcnt != 50) return 8;
  int64_t b4_col_agg_us = now_us() - t1;

  // Sliding window (size=1000, step=500) for device_id < 10: two offset tumbling passes unioned.
  t2 = now_us();
  sqlite3_prepare_v2(db,
      "SELECT device_id, (ts/500)*500 AS w, COUNT(*), AVG(val), MIN(val), MAX(val) FROM tele WHERE device_id<10 GROUP BY device_id, w "
      "UNION ALL "
      "SELECT device_id, (ts/500 - 1)*500 AS w, COUNT(*), AVG(val), MIN(val), MAX(val) FROM tele WHERE device_id<10 GROUP BY device_id, w",
      -1, &st, NULL);
  int wcnt = 0;
  while (sqlite3_step(st) == SQLITE_ROW) wcnt++;
  sqlite3_finalize(st);
  if (wcnt == 0) return 9;
  int64_t b4_win_us = now_us() - t2;

  int64_t t3 = now_us();
  sqlite3_prepare_v2(db,
      "SELECT device_id, val FROM ("
      "  SELECT device_id, val, ROW_NUMBER() OVER (PARTITION BY device_id ORDER BY ts DESC) AS rn FROM tele"
      ") WHERE rn=1", -1, &st, NULL);
  int lcnt = 0;
  while (sqlite3_step(st) == SQLITE_ROW) lcnt++;
  sqlite3_finalize(st);
  if (lcnt != 50) return 10;
  int64_t b4_latest_us = now_us() - t3;

  // --- B5: FTS5 BM25 (10k multilingual docs + 200 AND queries) ---
  static const char *vocab[20] = {
    "spindle", "overheating", "coolant", "alarm", "calibration",
    "invoice", "stripe", "milling", "laser", "aluminum",
    "фрезеровка", "шпиндель", "перегрев", "заказ", "станок",
    "доставка", "клиент", "график", "ошибка", "датчик"
  };
  t0 = now_us();
  exec_ok(db, "CREATE VIRTUAL TABLE docs USING fts5(doc_id UNINDEXED, body); BEGIN;");
  sqlite3_prepare_v2(db, "INSERT INTO docs VALUES(?,?)", -1, &st, NULL);
  char idbuf[32], txtbuf[256];
  for (int i = 0; i < 10000; i++) {
    snprintf(idbuf, sizeof(idbuf), "doc-%06d", i);
    snprintf(txtbuf, sizeof(txtbuf), "%s %s %s %s %s unit%d",
             vocab[i % 20], vocab[(i * 7 + 3) % 20], vocab[(i * 13 + 5) % 20],
             vocab[(i * 17 + 11) % 20], vocab[(i * 29 + 1) % 20], i % 250);
    sqlite3_bind_text(st, 1, idbuf, -1, SQLITE_TRANSIENT);
    sqlite3_bind_text(st, 2, txtbuf, -1, SQLITE_TRANSIENT);
    sqlite3_step(st);
    sqlite3_reset(st);
  }
  sqlite3_finalize(st);
  exec_ok(db, "COMMIT;");
  int64_t b5_index_us = now_us() - t0;

  t1 = now_us();
  sqlite3_prepare_v2(db, "SELECT doc_id, bm25(docs) FROM docs WHERE docs MATCH ? ORDER BY bm25(docs) LIMIT 10", -1, &st, NULL);
  int fts_hits = 0;
  char qbuf[128];
  for (int q = 0; q < 200; q++) {
    snprintf(qbuf, sizeof(qbuf), "%s AND %s", vocab[q % 20], vocab[(q * 3 + 1) % 20]);
    sqlite3_bind_text(st, 1, qbuf, -1, SQLITE_TRANSIENT);
    while (sqlite3_step(st) == SQLITE_ROW) fts_hits++;
    sqlite3_reset(st);
  }
  sqlite3_finalize(st);
  if (fts_hits == 0) return 11;
  int64_t b5_search_us = now_us() - t1;

  // --- B6: Vector exact scan stored as BLOB in SQLite (5k x 64-dim, 100 top-10 queries) ---
  const int n_vecs = 5000, dim = 64;
  float *vecs = malloc((size_t)n_vecs * dim * sizeof(float));
  for (int i = 0; i < n_vecs * dim; i++) vecs[i] = rng_f32();

  t0 = now_us();
  exec_ok(db, "CREATE TABLE vecs(id INTEGER PRIMARY KEY, emb BLOB NOT NULL); BEGIN;");
  sqlite3_prepare_v2(db, "INSERT INTO vecs VALUES(?,?)", -1, &st, NULL);
  for (int i = 0; i < n_vecs; i++) {
    sqlite3_bind_int(st, 1, i + 1);
    sqlite3_bind_blob(st, 2, vecs + (size_t)i * dim, dim * (int)sizeof(float), SQLITE_STATIC);
    sqlite3_step(st);
    sqlite3_reset(st);
  }
  sqlite3_finalize(st);
  exec_ok(db, "COMMIT;");
  int64_t b6_build_us = now_us() - t0;

  t1 = now_us();
  sqlite3_prepare_v2(db, "SELECT id, emb FROM vecs", -1, &st, NULL);
  int top_found = 0;
  for (int q = 0; q < 100; q++) {
    const float *qv = vecs + (size_t)((q * 37) % n_vecs) * dim;
    float qn = 0;
    for (int d = 0; d < dim; d++) qn += qv[d] * qv[d];
    qn = sqrtf(qn);
    float best_d[10];
    int best_id[10];
    for (int k = 0; k < 10; k++) { best_d[k] = 1e9f; best_id[k] = -1; }
    while (sqlite3_step(st) == SQLITE_ROW) {
      int id = sqlite3_column_int(st, 0);
      const float *v = (const float *)sqlite3_column_blob(st, 1);
      float dot = 0, vn = 0;
      for (int d = 0; d < dim; d++) { dot += qv[d] * v[d]; vn += v[d] * v[d]; }
      float dist = 1.0f - dot / (qn * sqrtf(vn));
      if (dist < best_d[9]) {
        int pos = 9;
        while (pos > 0 && dist < best_d[pos - 1]) {
          best_d[pos] = best_d[pos - 1];
          best_id[pos] = best_id[pos - 1];
          pos--;
        }
        best_d[pos] = dist;
        best_id[pos] = id;
      }
    }
    if (best_id[0] > 0) top_found++;
    sqlite3_reset(st);
  }
  sqlite3_finalize(st);
  if (top_found != 100) return 12;
  int64_t b6_search_us = now_us() - t1;

  free(vecs);
  sqlite3_close(db);

  printf("BENCH_JSON:{\"engine\":\"sqlite3-c\",\"b1_load_us\":%lld,\"b1_lookup_us\":%lld,\"b1_range_us\":%lld,"
         "\"b2_load_us\":%lld,\"b2_ancestors_us\":%lld,\"b2_subtree_us\":%lld,"
         "\"b3_load_us\":%lld,\"b3_conflict_us\":%lld,\"b3_gaps_us\":%lld,"
         "\"b4_col_load_us\":%lld,\"b4_col_agg_us\":%lld,\"b4_win_us\":%lld,\"b4_latest_us\":%lld,"
         "\"b5_index_us\":%lld,\"b5_search_us\":%lld,"
         "\"b6_build_us\":%lld,\"b6_search_us\":%lld,\"b6_recall_pct\":100.00}\n",
         (long long)b1_load_us, (long long)b1_lookup_us, (long long)b1_range_us,
         (long long)b2_load_us, (long long)b2_ancestors_us, (long long)b2_subtree_us,
         (long long)b3_load_us, (long long)b3_conflict_us, (long long)b3_gaps_us,
         (long long)b4_col_load_us, (long long)b4_col_agg_us, (long long)b4_win_us, (long long)b4_latest_us,
         (long long)b5_index_us, (long long)b5_search_us,
         (long long)b6_build_us, (long long)b6_search_us);
  return 0;
}
