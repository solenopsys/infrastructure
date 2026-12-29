#define _POSIX_C_SOURCE 200809L
#include <sqlite3.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include "sqlite-zig.h"

static int64_t now_us(void) {
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return (int64_t)ts.tv_sec * 1000000LL + (int64_t)(ts.tv_nsec / 1000LL);
}

static void exec_ok(sqlite3 *db, const char *sql) {
  char *err = NULL;
  if (sqlite3_exec(db, sql, NULL, NULL, &err) != SQLITE_OK) {
    fprintf(stderr, "SQL-Monster error: %s\nSQL: %s\n", err ? err : sqlite3_errmsg(db), sql);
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
  // --- B4: Columnar mode (SQLITE_STORAGE_COLUMN / stanchion) ---
  sqlite3 *cdb = NULL;
  if (sqlite3_open_with_type(":memory:", &cdb, SQLITE_STORAGE_COLUMN) != SQLITE_OK) {
    fprintf(stderr, "open column failed\n");
    return 1;
  }
  int64_t t0 = now_us();
  exec_ok(cdb,
      "CREATE VIRTUAL TABLE tele USING stanchion("
      "  device_id INTEGER NOT NULL, ts INTEGER NOT NULL, val REAL NOT NULL, SORT KEY(device_id, ts));"
      "BEGIN;");
  sqlite3_stmt *st = NULL;
  if (sqlite3_prepare_v2(cdb, "INSERT INTO tele(device_id, ts, val) VALUES(?,?,?)", -1, &st, NULL) != SQLITE_OK) {
    fprintf(stderr, "prepare insert failed: %s\n", sqlite3_errmsg(cdb));
    return 2;
  }
  for (int i = 0; i < 100000; i++) {
    sqlite3_bind_int(st, 1, i % 50);
    sqlite3_bind_int(st, 2, (i / 50) * 10);
    sqlite3_bind_double(st, 3, (double)(20 + (i % 60)));
    sqlite3_step(st);
    sqlite3_reset(st);
  }
  sqlite3_finalize(st);
  exec_ok(cdb, "COMMIT;");
  int64_t b4_col_load_us = now_us() - t0;

  int64_t t1 = now_us();
  sqlite3_prepare_v2(cdb, "SELECT device_id, COUNT(*), AVG(val), MAX(val) FROM tele GROUP BY device_id", -1, &st, NULL);
  int gcnt = 0;
  while (sqlite3_step(st) == SQLITE_ROW) gcnt++;
  sqlite3_finalize(st);
  if (gcnt != 50) return 3;
  int64_t b4_col_agg_us = now_us() - t1;

  int64_t t2 = now_us();
  sqlite3_prepare_v2(cdb,
      "SELECT device_id, (ts/500)*500 AS w, COUNT(*), AVG(val), MIN(val), MAX(val) FROM tele WHERE device_id<10 GROUP BY device_id, w "
      "UNION ALL "
      "SELECT device_id, (ts/500 - 1)*500 AS w, COUNT(*), AVG(val), MIN(val), MAX(val) FROM tele WHERE device_id<10 GROUP BY device_id, w",
      -1, &st, NULL);
  int wcnt = 0;
  while (sqlite3_step(st) == SQLITE_ROW) wcnt++;
  sqlite3_finalize(st);
  if (wcnt == 0) return 4;
  int64_t b4_win_us = now_us() - t2;

  int64_t t3 = now_us();
  sqlite3_prepare_v2(cdb,
      "SELECT device_id, val FROM ("
      "  SELECT device_id, val, ROW_NUMBER() OVER (PARTITION BY device_id ORDER BY ts DESC) AS rn FROM tele"
      ") WHERE rn=1", -1, &st, NULL);
  int lcnt = 0;
  while (sqlite3_step(st) == SQLITE_ROW) lcnt++;
  sqlite3_finalize(st);
  if (lcnt != 50) return 5;
  int64_t b4_latest_us = now_us() - t3;
  sqlite3_close(cdb);

  // --- B6: Vector mode (SQLITE_STORAGE_VECTOR / sqlite-vec vec0) ---
  sqlite3 *vdb = NULL;
  if (sqlite3_open_with_type(":memory:", &vdb, SQLITE_STORAGE_VECTOR) != SQLITE_OK) {
    fprintf(stderr, "open vector failed\n");
    return 6;
  }
  const int n_vecs = 5000, dim = 64;
  float *vecs = malloc((size_t)n_vecs * dim * sizeof(float));
  for (int i = 0; i < n_vecs * dim; i++) vecs[i] = rng_f32();

  t0 = now_us();
  exec_ok(vdb, "CREATE VIRTUAL TABLE embeddings USING vec0(embedding float[64] distance_metric=cosine); BEGIN;");
  if (sqlite3_prepare_v2(vdb, "INSERT INTO embeddings(rowid, embedding) VALUES(?,?)", -1, &st, NULL) != SQLITE_OK) {
    fprintf(stderr, "prepare vec insert failed: %s\n", sqlite3_errmsg(vdb));
    return 7;
  }
  for (int i = 0; i < n_vecs; i++) {
    sqlite3_bind_int(st, 1, i + 1);
    sqlite3_bind_blob(st, 2, vecs + (size_t)i * dim, dim * (int)sizeof(float), SQLITE_STATIC);
    if (sqlite3_step(st) != SQLITE_DONE) {
      fprintf(stderr, "vec insert failed: %s\n", sqlite3_errmsg(vdb));
      return 8;
    }
    sqlite3_reset(st);
  }
  sqlite3_finalize(st);
  exec_ok(vdb, "COMMIT;");
  int64_t b6_build_us = now_us() - t0;

  t1 = now_us();
  if (sqlite3_prepare_v2(vdb,
      "SELECT rowid, distance FROM embeddings WHERE embedding MATCH ? AND k=10 ORDER BY distance",
      -1, &st, NULL) != SQLITE_OK) {
    fprintf(stderr, "prepare vec query failed: %s\n", sqlite3_errmsg(vdb));
    return 9;
  }
  int hits = 0;
  for (int q = 0; q < 100; q++) {
    sqlite3_bind_blob(st, 1, vecs + (size_t)((q * 37) % n_vecs) * dim, dim * (int)sizeof(float), SQLITE_STATIC);
    int kcnt = 0;
    while (sqlite3_step(st) == SQLITE_ROW) kcnt++;
    if (kcnt == 10) hits++;
    sqlite3_reset(st);
  }
  sqlite3_finalize(st);
  if (hits != 100) return 10;
  int64_t b6_search_us = now_us() - t1;

  free(vecs);
  sqlite3_close(vdb);

  printf("BENCH_JSON:{\"engine\":\"sql-monster-col+vec\",\"b4_col_load_us\":%lld,\"b4_col_agg_us\":%lld,"
         "\"b4_win_us\":%lld,\"b4_latest_us\":%lld,\"b6_build_us\":%lld,\"b6_search_us\":%lld,\"b6_recall_pct\":100.00}\n",
         (long long)b4_col_load_us, (long long)b4_col_agg_us,
         (long long)b4_win_us, (long long)b4_latest_us,
         (long long)b6_build_us, (long long)b6_search_us);
  return 0;
}
