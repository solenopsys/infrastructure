#define _POSIX_C_SOURCE 200809L
#include <endian.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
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

static void put_be64(uint8_t *dst, uint64_t v) {
  uint64_t be = __builtin_bswap64(v);
  memcpy(dst, &be, 8);
}

static uint64_t get_be64(const uint8_t *src) {
  uint64_t be;
  memcpy(&be, src, 8);
  return __builtin_bswap64(be);
}

int main(void) {
  char dir[] = "/tmp/mdbx-bench-XXXXXX";
  if (!mkdtemp(dir)) { perror("mkdtemp"); return 1; }

  MDBX_env *env = NULL;
  check(mdbx_env_create(&env), "env_create");
  check(mdbx_env_set_maxdbs(env, 12), "set_maxdbs");
  check(mdbx_env_set_geometry(env, -1, -1, 512LL * 1024 * 1024, -1, -1, -1), "geometry");
  check(mdbx_env_open(env, dir, MDBX_WRITEMAP | MDBX_SAFE_NOSYNC | MDBX_LIFORECLAIM, 0664), "env_open");

  MDBX_txn *txn = NULL;
  MDBX_dbi dbi_pk, dbi_idx, dbi_tree_pk, dbi_tree_par, dbi_slot_idx, dbi_fts;

  // --- B1: Relational 50k load + 5k point lookups + 200 range scans ---
  int64_t t0 = now_us();
  check(mdbx_txn_begin(env, NULL, 0, &txn), "b1_tx");
  check(mdbx_dbi_open(txn, "b1_pk", MDBX_CREATE, &dbi_pk), "b1_pk");
  check(mdbx_dbi_open(txn, "b1_idx", MDBX_CREATE, &dbi_idx), "b1_idx");
  for (int i = 0; i < 50000; i++) {
    uint8_t pk[8], ik[24], val[32];
    put_be64(pk, (uint64_t)i);
    uint64_t reg = (uint64_t)(i % 20);
    uint64_t score = (uint64_t)((i * 37) % 10000);
    put_be64(ik, reg);
    put_be64(ik + 8, score);
    put_be64(ik + 16, (uint64_t)i);
    put_be64(val, score);
    snprintf((char *)(val + 8), 24, "client-%08d", i);
    MDBX_val k = { pk, 8 }, v = { val, 24 };
    check(mdbx_put(txn, dbi_pk, &k, &v, 0), "b1_put_pk");
    MDBX_val ikv = { ik, 24 }, iv = { "", 0 };
    check(mdbx_put(txn, dbi_idx, &ikv, &iv, 0), "b1_put_idx");
  }
  check(mdbx_txn_commit(txn), "b1_commit");
  int64_t b1_load_us = now_us() - t0;

  int64_t t1 = now_us();
  check(mdbx_txn_begin(env, NULL, MDBX_TXN_RDONLY, &txn), "b1_ro");
  int found = 0;
  for (int i = 0; i < 5000; i++) {
    uint8_t pk[8];
    put_be64(pk, (uint64_t)((i * 9973) % 50000));
    MDBX_val k = { pk, 8 }, v = { 0 };
    if (mdbx_get(txn, dbi_pk, &k, &v) == MDBX_SUCCESS) found++;
  }
  if (found != 5000) return 2;
  int64_t b1_lookup_us = now_us() - t1;

  int64_t t2 = now_us();
  MDBX_cursor *cur = NULL;
  check(mdbx_cursor_open(txn, dbi_idx, &cur), "b1_cur");
  int range_hits = 0;
  for (int i = 0; i < 200; i++) {
    uint8_t lo[24], hi[24];
    put_be64(lo, (uint64_t)(i % 20)); put_be64(lo + 8, 5000); put_be64(lo + 16, 0);
    put_be64(hi, (uint64_t)(i % 20)); put_be64(hi + 8, 6000); put_be64(hi + 16, 0);
    MDBX_val k = { lo, 24 }, v = { 0 };
    int rc = mdbx_cursor_get(cur, &k, &v, MDBX_SET_RANGE);
    while (rc == MDBX_SUCCESS && k.iov_len == 24 && memcmp(k.iov_base, hi, 16) < 0) {
      range_hits++;
      rc = mdbx_cursor_get(cur, &k, &v, MDBX_NEXT);
    }
  }
  mdbx_cursor_close(cur);
  mdbx_txn_abort(txn);
  if (range_hits == 0) return 3;
  int64_t b1_range_us = now_us() - t2;

  // --- B2: Hierarchy Graph 20k nodes (500 ancestors + 50 subtrees) ---
  t0 = now_us();
  check(mdbx_txn_begin(env, NULL, 0, &txn), "b2_tx");
  check(mdbx_dbi_open(txn, "b2_pk", MDBX_CREATE, &dbi_tree_pk), "b2_pk");
  check(mdbx_dbi_open(txn, "b2_par", MDBX_CREATE, &dbi_tree_par), "b2_par");
  for (int i = 0; i < 20000; i++) {
    uint8_t pk[8], pv[8], sk[16];
    put_be64(pk, (uint64_t)i);
    uint64_t parent = (i == 0) ? UINT64_MAX : (uint64_t)((i - 1) / 8);
    put_be64(pv, parent);
    MDBX_val k = { pk, 8 }, v = { pv, 8 };
    check(mdbx_put(txn, dbi_tree_pk, &k, &v, 0), "b2_put_pk");
    if (i > 0) {
      put_be64(sk, parent);
      put_be64(sk + 8, (uint64_t)i);
      MDBX_val skv = { sk, 16 }, ev = { "", 0 };
      check(mdbx_put(txn, dbi_tree_par, &skv, &ev, 0), "b2_put_par");
    }
  }
  check(mdbx_txn_commit(txn), "b2_commit");
  int64_t b2_load_us = now_us() - t0;

  check(mdbx_txn_begin(env, NULL, MDBX_TXN_RDONLY, &txn), "b2_ro");
  t1 = now_us();
  int anc_total = 0;
  for (int i = 0; i < 500; i++) {
    uint64_t curr = (uint64_t)(10000 + (i * 19) % 9999);
    while (curr != UINT64_MAX) {
      uint8_t pk[8]; put_be64(pk, curr);
      MDBX_val k = { pk, 8 }, v = { 0 };
      if (mdbx_get(txn, dbi_tree_pk, &k, &v) != MDBX_SUCCESS) break;
      anc_total++;
      curr = get_be64((const uint8_t *)v.iov_base);
    }
  }
  int64_t b2_ancestors_us = now_us() - t1;

  t2 = now_us();
  check(mdbx_cursor_open(txn, dbi_tree_par, &cur), "b2_cur");
  uint64_t *queue = malloc(20000 * sizeof(uint64_t));
  int sub_total = 0;
  for (int r = 1; r <= 50; r++) {
    int qh = 0, qt = 0;
    queue[qt++] = (uint64_t)r;
    while (qh < qt) {
      uint64_t p = queue[qh++];
      uint8_t sk[16]; put_be64(sk, p); put_be64(sk + 8, 0);
      MDBX_val k = { sk, 16 }, v = { 0 };
      int rc = mdbx_cursor_get(cur, &k, &v, MDBX_SET_RANGE);
      while (rc == MDBX_SUCCESS && k.iov_len == 16 && get_be64((const uint8_t *)k.iov_base) == p) {
        uint64_t ch = get_be64((const uint8_t *)k.iov_base + 8);
        queue[qt++] = ch;
        sub_total++;
        rc = mdbx_cursor_get(cur, &k, &v, MDBX_NEXT);
      }
    }
  }
  free(queue);
  mdbx_cursor_close(cur);
  mdbx_txn_abort(txn);
  int64_t b2_subtree_us = now_us() - t2;

  // --- B3: Intervals 50k schedule slots (1k conflicts + 100 freeGaps) ---
  t0 = now_us();
  check(mdbx_txn_begin(env, NULL, 0, &txn), "b3_tx");
  check(mdbx_dbi_open(txn, "b3_slots", MDBX_CREATE, &dbi_slot_idx), "b3_slots");
  for (int i = 0; i < 50000; i++) {
    uint64_t eq = (uint64_t)(i % 100);
    uint64_t s = (uint64_t)((i / 100) * 100 + 10);
    uint64_t e = s + 60;
    uint8_t key[24], val[8];
    put_be64(key, eq); put_be64(key + 8, s); put_be64(key + 16, (uint64_t)i);
    put_be64(val, e);
    MDBX_val k = { key, 24 }, v = { val, 8 };
    check(mdbx_put(txn, dbi_slot_idx, &k, &v, 0), "b3_put");
  }
  check(mdbx_txn_commit(txn), "b3_commit");
  int64_t b3_load_us = now_us() - t0;

  check(mdbx_txn_begin(env, NULL, MDBX_TXN_RDONLY, &txn), "b3_ro");
  check(mdbx_cursor_open(txn, dbi_slot_idx, &cur), "b3_cur");
  t1 = now_us();
  int conflicts = 0;
  for (int i = 0; i < 1000; i++) {
    uint64_t eq = (uint64_t)(i % 100);
    uint64_t s = (uint64_t)(((i * 17) % 480) * 100 + 30);
    uint64_t e = s + 25;
    uint8_t lo[24]; put_be64(lo, eq); put_be64(lo + 8, 0); put_be64(lo + 16, 0);
    MDBX_val k = { lo, 24 }, v = { 0 };
    int rc = mdbx_cursor_get(cur, &k, &v, MDBX_SET_RANGE);
    while (rc == MDBX_SUCCESS && k.iov_len == 24 && get_be64((const uint8_t *)k.iov_base) == eq) {
      uint64_t ss = get_be64((const uint8_t *)k.iov_base + 8);
      if (ss >= e) break;
      uint64_t se = get_be64((const uint8_t *)v.iov_base);
      if (se > s) { conflicts++; break; }
      rc = mdbx_cursor_get(cur, &k, &v, MDBX_NEXT);
    }
  }
  int64_t b3_conflict_us = now_us() - t1;

  t2 = now_us();
  int gaps_total = 0;
  for (int e = 0; e < 100; e++) {
    uint8_t lo[24]; put_be64(lo, (uint64_t)e); put_be64(lo + 8, 0); put_be64(lo + 16, 0);
    MDBX_val k = { lo, 24 }, v = { 0 };
    int rc = mdbx_cursor_get(cur, &k, &v, MDBX_SET_RANGE);
    uint64_t cursor = 0;
    while (rc == MDBX_SUCCESS && k.iov_len == 24 && get_be64((const uint8_t *)k.iov_base) == (uint64_t)e) {
      uint64_t ss = get_be64((const uint8_t *)k.iov_base + 8);
      if (ss >= 10000) break;
      uint64_t se = get_be64((const uint8_t *)v.iov_base);
      if (se > 10000) se = 10000;
      if (ss > cursor && ss - cursor >= 20) gaps_total++;
      if (se > cursor) cursor = se;
      rc = mdbx_cursor_get(cur, &k, &v, MDBX_NEXT);
    }
    if (10000 > cursor && 10000 - cursor >= 20) gaps_total++;
  }
  mdbx_cursor_close(cur);
  mdbx_txn_abort(txn);
  int64_t b3_gaps_us = now_us() - t2;

  // --- B5: FTS inverted index in MDBX (10k docs + 200 AND queries) ---
  static const char *vocab[20] = {
    "spindle", "overheating", "coolant", "alarm", "calibration",
    "invoice", "stripe", "milling", "laser", "aluminum",
    "фрезеровка", "шпиндель", "перегрев", "заказ", "станок",
    "доставка", "клиент", "график", "ошибка", "датчик"
  };
  t0 = now_us();
  check(mdbx_txn_begin(env, NULL, 0, &txn), "b5_tx");
  check(mdbx_dbi_open(txn, "b5_fts", MDBX_CREATE, &dbi_fts), "b5_fts");
  for (int i = 0; i < 10000; i++) {
    const char *terms[5] = {
      vocab[i % 20], vocab[(i * 7 + 3) % 20], vocab[(i * 13 + 5) % 20],
      vocab[(i * 17 + 11) % 20], vocab[(i * 29 + 1) % 20]
    };
    for (int t = 0; t < 5; t++) {
      uint8_t pkey[64];
      size_t tlen = strlen(terms[t]);
      memcpy(pkey, terms[t], tlen);
      pkey[tlen] = 0;
      put_be64(pkey + tlen + 1, (uint64_t)i);
      uint32_t tf = 1;
      MDBX_val k = { pkey, tlen + 9 }, v = { &tf, 4 };
      check(mdbx_put(txn, dbi_fts, &k, &v, 0), "b5_put");
    }
  }
  check(mdbx_txn_commit(txn), "b5_commit");
  int64_t b5_index_us = now_us() - t0;

  check(mdbx_txn_begin(env, NULL, MDBX_TXN_RDONLY, &txn), "b5_ro");
  check(mdbx_cursor_open(txn, dbi_fts, &cur), "b5_cur");
  t1 = now_us();
  uint8_t *seen = calloc(10000, 1);
  int fts_hits = 0;
  for (int q = 0; q < 200; q++) {
    memset(seen, 0, 10000);
    const char *tA = vocab[q % 20];
    const char *tB = vocab[(q * 3 + 1) % 20];
    size_t la = strlen(tA), lb = strlen(tB);
    uint8_t pkey[64];
    memcpy(pkey, tA, la); pkey[la] = 0; memset(pkey + la + 1, 0, 8);
    MDBX_val k = { pkey, la + 9 }, v = { 0 };
    int rc = mdbx_cursor_get(cur, &k, &v, MDBX_SET_RANGE);
    while (rc == MDBX_SUCCESS && k.iov_len == la + 9 && memcmp(k.iov_base, pkey, la + 1) == 0) {
      uint64_t doc = get_be64((const uint8_t *)k.iov_base + la + 1);
      if (doc < 10000) seen[doc] = 1;
      rc = mdbx_cursor_get(cur, &k, &v, MDBX_NEXT);
    }
    memcpy(pkey, tB, lb); pkey[lb] = 0; memset(pkey + lb + 1, 0, 8);
    k.iov_base = pkey; k.iov_len = lb + 9;
    rc = mdbx_cursor_get(cur, &k, &v, MDBX_SET_RANGE);
    int matched = 0;
    while (rc == MDBX_SUCCESS && k.iov_len == lb + 9 && memcmp(k.iov_base, pkey, lb + 1) == 0) {
      uint64_t doc = get_be64((const uint8_t *)k.iov_base + lb + 1);
      if (doc < 10000 && seen[doc]) {
        if (++matched <= 10) fts_hits++;
      }
      rc = mdbx_cursor_get(cur, &k, &v, MDBX_NEXT);
    }
  }
  free(seen);
  mdbx_cursor_close(cur);
  mdbx_txn_abort(txn);
  int64_t b5_search_us = now_us() - t1;

  mdbx_env_close(env);
  char cmd[256];
  snprintf(cmd, sizeof(cmd), "rm -rf %s", dir);
  (void)system(cmd);

  printf("BENCH_JSON:{\"engine\":\"libmdbx\",\"b1_load_us\":%lld,\"b1_lookup_us\":%lld,\"b1_range_us\":%lld,"
         "\"b2_load_us\":%lld,\"b2_ancestors_us\":%lld,\"b2_subtree_us\":%lld,"
         "\"b3_load_us\":%lld,\"b3_conflict_us\":%lld,\"b3_gaps_us\":%lld,"
         "\"b5_index_us\":%lld,\"b5_search_us\":%lld}\n",
         (long long)b1_load_us, (long long)b1_lookup_us, (long long)b1_range_us,
         (long long)b2_load_us, (long long)b2_ancestors_us, (long long)b2_subtree_us,
         (long long)b3_load_us, (long long)b3_conflict_us, (long long)b3_gaps_us,
         (long long)b5_index_us, (long long)b5_search_us);
  return 0;
}
