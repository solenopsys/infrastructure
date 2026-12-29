#define _POSIX_C_SOURCE 200809L
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#include "mdbx.h"

static int64_t now_us(void) {
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return (int64_t)ts.tv_sec * 1000000LL + (int64_t)(ts.tv_nsec / 1000LL);
}

static void check(int rc, const char *ctx) {
  if (rc != MDBX_SUCCESS && rc != MDBX_NOTFOUND) {
    fprintf(stderr, "MDBX error (%s): %s (%d)\n", ctx, mdbx_strerror(rc), rc);
    exit(1);
  }
}

static void put_be32(uint8_t *p, uint32_t v) {
  uint32_t be = __builtin_bswap32(v);
  memcpy(p, &be, 4);
}
static uint32_t get_be32(const uint8_t *p) {
  uint32_t be;
  memcpy(&be, p, 4);
  return __builtin_bswap32(be);
}

int main(void) {
  const uint32_t n_nodes = 50000;
  const size_t n_edges = 500000;

  char dir[] = "/tmp/mdbx-graph-XXXXXX";
  if (!mkdtemp(dir)) { perror("mkdtemp"); return 1; }

  MDBX_env *env = NULL;
  check(mdbx_env_create(&env), "env_create");
  check(mdbx_env_set_maxdbs(env, 8), "set_maxdbs");
  check(mdbx_env_set_geometry(env, -1, -1, 512LL * 1024 * 1024, -1, -1, -1), "geometry");
  check(mdbx_env_open(env, dir, MDBX_WRITEMAP | MDBX_SAFE_NOSYNC | MDBX_LIFORECLAIM, 0664), "env_open");

  MDBX_txn *txn = NULL;
  MDBX_dbi dbi_fwd, dbi_bwd;

  // G1: Load 500k edges into forward + backward MDBX B+Trees
  int64_t t0 = now_us();
  check(mdbx_txn_begin(env, NULL, 0, &txn), "g1_tx");
  check(mdbx_dbi_open(txn, "fwd", MDBX_CREATE, &dbi_fwd), "fwd");
  check(mdbx_dbi_open(txn, "bwd", MDBX_CREATE, &dbi_bwd), "bwd");
  uint64_t rng = 0x123456789abcdef0ULL;
  for (size_t i = 0; i < n_edges; i++) {
    uint32_t src = (uint32_t)(i % n_nodes);
    rng = rng * 6364136223846793005ULL + 1442695040888963407ULL;
    uint32_t dst = ((rng & 0xFF) < 153)
        ? (uint32_t)(((uint64_t)src + 1 + ((rng >> 16) % 25)) % n_nodes)
        : (uint32_t)((rng >> 24) % n_nodes);
    if (dst == src) dst = (src + 1) % n_nodes;
    float w = (float)(50 + ((rng >> 8) % 51)) / 100.0f;

    uint8_t fk[12], bk[12];
    put_be32(fk, src); put_be32(fk + 4, dst); put_be32(fk + 8, (uint32_t)i);
    put_be32(bk, dst); put_be32(bk + 4, src); put_be32(bk + 8, (uint32_t)i);
    MDBX_val k1 = { fk, 12 }, v1 = { &w, 4 };
    MDBX_val k2 = { bk, 12 }, v2 = { &w, 4 };
    check(mdbx_put(txn, dbi_fwd, &k1, &v1, 0), "put_fwd");
    check(mdbx_put(txn, dbi_bwd, &k2, &v2, 0), "put_bwd");
  }
  check(mdbx_txn_commit(txn), "g1_commit");
  int64_t g1_build_us = now_us() - t0;

  check(mdbx_txn_begin(env, NULL, MDBX_TXN_RDONLY, &txn), "ro");
  MDBX_cursor *cf = NULL, *cb = NULL;
  check(mdbx_cursor_open(txn, dbi_fwd, &cf), "cf");
  check(mdbx_cursor_open(txn, dbi_bwd, &cb), "cb");

  // G2: 2,000 2-hop ego expansions (w >= 0.6, max 128 nodes)
  uint32_t *vis = calloc(n_nodes, sizeof(uint32_t));
  uint32_t *q1 = malloc(256 * sizeof(uint32_t));
  uint32_t gen = 1;
  int64_t t1 = now_us();
  size_t ego_total = 0;
  for (size_t i = 0; i < 2000; i++, gen++) {
    uint32_t c = (uint32_t)((i * 997) % n_nodes);
    vis[c] = gen;
    size_t count = 1, h1 = 0;
    uint8_t seek[12]; put_be32(seek, c); put_be32(seek + 4, 0); put_be32(seek + 8, 0);
    MDBX_val k = { seek, 12 }, v = { 0 };
    int rc = mdbx_cursor_get(cf, &k, &v, MDBX_SET_RANGE);
    while (rc == MDBX_SUCCESS && get_be32((const uint8_t *)k.iov_base) == c) {
      float w; memcpy(&w, v.iov_base, 4);
      if (w >= 0.6f) {
        uint32_t nb = get_be32((const uint8_t *)k.iov_base + 4);
        if (vis[nb] != gen && count < 128) { vis[nb] = gen; q1[h1++] = nb; count++; }
      }
      rc = mdbx_cursor_get(cf, &k, &v, MDBX_NEXT);
    }
    for (size_t h = 0; h < h1 && count < 128; h++) {
      uint32_t u = q1[h];
      put_be32(seek, u); put_be32(seek + 4, 0); put_be32(seek + 8, 0);
      k.iov_base = seek; k.iov_len = 12;
      rc = mdbx_cursor_get(cf, &k, &v, MDBX_SET_RANGE);
      while (rc == MDBX_SUCCESS && get_be32((const uint8_t *)k.iov_base) == u && count < 128) {
        float w; memcpy(&w, v.iov_base, 4);
        if (w >= 0.6f) {
          uint32_t nb = get_be32((const uint8_t *)k.iov_base + 4);
          if (vis[nb] != gen) { vis[nb] = gen; count++; }
        }
        rc = mdbx_cursor_get(cf, &k, &v, MDBX_NEXT);
      }
    }
    ego_total += count;
  }
  int64_t g2_ego_us = now_us() - t1;
  free(q1);

  // G3: 500 Bidirectional BFS shortest paths over MDBX cursors
  uint32_t *f_vis = calloc(n_nodes, sizeof(uint32_t));
  uint32_t *b_vis = calloc(n_nodes, sizeof(uint32_t));
  uint32_t *fq = malloc(n_nodes * sizeof(uint32_t));
  uint32_t *bq = malloc(n_nodes * sizeof(uint32_t));
  uint32_t *nq = malloc(n_nodes * sizeof(uint32_t));
  int64_t t2 = now_us();
  size_t paths_found = 0;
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
      uint8_t seek[12];
      if (fl <= bl) {
        for (size_t m = 0; m < fl && !found; m++) {
          uint32_t u = fq[m];
          put_be32(seek, u); put_be32(seek + 4, 0); put_be32(seek + 8, 0);
          MDBX_val k = { seek, 12 }, v = { 0 };
          int rc = mdbx_cursor_get(cf, &k, &v, MDBX_SET_RANGE);
          while (rc == MDBX_SUCCESS && get_be32((const uint8_t *)k.iov_base) == u) {
            uint32_t nb = get_be32((const uint8_t *)k.iov_base + 4);
            if (f_vis[nb] != gen) {
              f_vis[nb] = gen;
              if (b_vis[nb] == gen) { found = 1; break; }
              nq[nl++] = nb;
            }
            rc = mdbx_cursor_get(cf, &k, &v, MDBX_NEXT);
          }
        }
        uint32_t *tmp = fq; fq = nq; nq = tmp; fl = nl;
      } else {
        for (size_t m = 0; m < bl && !found; m++) {
          uint32_t u = bq[m];
          put_be32(seek, u); put_be32(seek + 4, 0); put_be32(seek + 8, 0);
          MDBX_val k = { seek, 12 }, v = { 0 };
          int rc = mdbx_cursor_get(cb, &k, &v, MDBX_SET_RANGE);
          while (rc == MDBX_SUCCESS && get_be32((const uint8_t *)k.iov_base) == u) {
            uint32_t nb = get_be32((const uint8_t *)k.iov_base + 4);
            if (b_vis[nb] != gen) {
              b_vis[nb] = gen;
              if (f_vis[nb] == gen) { found = 1; break; }
              nq[nl++] = nb;
            }
            rc = mdbx_cursor_get(cb, &k, &v, MDBX_NEXT);
          }
        }
        uint32_t *tmp = bq; bq = nq; nq = tmp; bl = nl;
      }
    }
    if (found) paths_found++;
  }
  int64_t g3_shortest_us = now_us() - t2;
  free(f_vis); free(b_vis); free(fq); free(bq); free(nq);

  // G4: PageRank (20 iterations scanning fwd B+Tree cursor)
  double *rank = malloc(n_nodes * sizeof(double));
  double *next = malloc(n_nodes * sizeof(double));
  uint32_t *deg = calloc(n_nodes, sizeof(uint32_t));
  int64_t t3 = now_us();
  MDBX_val k = { 0 }, v = { 0 };
  int rc = mdbx_cursor_get(cf, &k, &v, MDBX_FIRST);
  while (rc == MDBX_SUCCESS) {
    deg[get_be32((const uint8_t *)k.iov_base)]++;
    rc = mdbx_cursor_get(cf, &k, &v, MDBX_NEXT);
  }
  double inv_n = 1.0 / (double)n_nodes;
  for (uint32_t u = 0; u < n_nodes; u++) rank[u] = inv_n;
  for (int it = 0; it < 20; it++) {
    memset(next, 0, n_nodes * sizeof(double));
    double dang = 0.0;
    for (uint32_t u = 0; u < n_nodes; u++) if (deg[u] == 0) dang += rank[u];
    rc = mdbx_cursor_get(cf, &k, &v, MDBX_FIRST);
    while (rc == MDBX_SUCCESS) {
      uint32_t u = get_be32((const uint8_t *)k.iov_base);
      uint32_t dst = get_be32((const uint8_t *)k.iov_base + 4);
      next[dst] += 0.85 * rank[u] / (double)deg[u];
      rc = mdbx_cursor_get(cf, &k, &v, MDBX_NEXT);
    }
    double base = (0.15 + 0.85 * dang) * inv_n;
    for (uint32_t u = 0; u < n_nodes; u++) rank[u] = next[u] + base;
  }
  int64_t g4_pagerank_us = now_us() - t3;
  free(rank); free(next); free(deg);

  // G6: 500 Adamic-Adar 2-hop similarity queries via fwd -> bwd cursors
  double *scores = calloc(n_nodes, sizeof(double));
  uint32_t *touched = malloc(n_nodes * sizeof(uint32_t));
  int64_t t6 = now_us();
  size_t sim_total = 0;
  for (size_t i = 0; i < 500; i++, gen++) {
    uint32_t u = (uint32_t)((i * 97) % n_nodes);
    size_t n_touched = 0;
    uint8_t seek[12]; put_be32(seek, u); put_be32(seek + 4, 0); put_be32(seek + 8, 0);
    MDBX_val kf = { seek, 12 }, vf = { 0 };
    int rcf = mdbx_cursor_get(cf, &kf, &vf, MDBX_SET_RANGE);
    uint32_t prev_mid = UINT32_MAX;
    while (rcf == MDBX_SUCCESS && get_be32((const uint8_t *)kf.iov_base) == u) {
      uint32_t mid = get_be32((const uint8_t *)kf.iov_base + 4);
      if (mid != prev_mid) {
        prev_mid = mid;
        uint8_t sb[12]; put_be32(sb, mid); put_be32(sb + 4, 0); put_be32(sb + 8, 0);
        MDBX_val kb = { sb, 12 }, vb = { 0 };
        int rcb = mdbx_cursor_get(cb, &kb, &vb, MDBX_SET_RANGE);
        uint32_t prev_c = UINT32_MAX;
        while (rcb == MDBX_SUCCESS && get_be32((const uint8_t *)kb.iov_base) == mid) {
          uint32_t c = get_be32((const uint8_t *)kb.iov_base + 4);
          if (c != u && c != prev_c) {
            prev_c = c;
            if (vis[c] != gen) { vis[c] = gen; scores[c] = 1.0; touched[n_touched++] = c; }
            else scores[c] += 1.0;
          }
          rcb = mdbx_cursor_get(cb, &kb, &vb, MDBX_NEXT);
        }
      }
      rcf = mdbx_cursor_get(cf, &kf, &vf, MDBX_NEXT);
    }
    sim_total += (n_touched < 10 ? n_touched : 10);
  }
  int64_t g6_similar_us = now_us() - t6;
  free(scores); free(touched); free(vis);

  mdbx_cursor_close(cf); mdbx_cursor_close(cb);
  mdbx_txn_abort(txn);
  mdbx_env_close(env);
  char cmd[256];
  snprintf(cmd, sizeof(cmd), "rm -rf %s", dir);
  (void)system(cmd);

  printf("BENCH_JSON:{\"engine\":\"libmdbx\",\"g1_build_us\":%lld,\"g2_ego_us\":%lld,"
         "\"g3_shortest_us\":%lld,\"g4_pagerank_us\":%lld,\"g6_similar_us\":%lld}\n",
         (long long)g1_build_us, (long long)g2_ego_us,
         (long long)g3_shortest_us, (long long)g4_pagerank_us, (long long)g6_similar_us);
  return 0;
}
