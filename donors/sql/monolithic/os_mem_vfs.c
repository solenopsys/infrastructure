#include <sqlite3.h>
#include <string.h>

static int noOpen(sqlite3_vfs *vfs, const char *name, sqlite3_file *file, int flags, int *outFlags) {
  (void)vfs; (void)name; (void)file; (void)flags; (void)outFlags;
  return SQLITE_CANTOPEN;
}
static int noDelete(sqlite3_vfs *vfs, const char *name, int syncDir) {
  (void)vfs; (void)name; (void)syncDir; return SQLITE_OK;
}
static int noAccess(sqlite3_vfs *vfs, const char *name, int flags, int *result) {
  (void)vfs; (void)name; (void)flags; *result = 0; return SQLITE_OK;
}
static int fullPath(sqlite3_vfs *vfs, const char *name, int size, char *out) {
  (void)vfs;
  size_t n = strlen(name);
  if (n + 1 > (size_t)size) return SQLITE_CANTOPEN;
  memcpy(out, name, n + 1);
  return SQLITE_OK;
}
static void *noDlOpen(sqlite3_vfs *vfs, const char *path) { (void)vfs; (void)path; return 0; }
static void noDlError(sqlite3_vfs *vfs, int n, char *out) { (void)vfs; if (n > 0) out[0] = 0; }
static void (*noDlSym(sqlite3_vfs *vfs, void *handle, const char *name))(void) {
  (void)vfs; (void)handle; (void)name; return 0;
}
static void noDlClose(sqlite3_vfs *vfs, void *handle) { (void)vfs; (void)handle; }
static int randomBytes(sqlite3_vfs *vfs, int n, char *out) {
  static unsigned int state = 0x6d637265;
  (void)vfs;
  for (int i = 0; i < n; ++i) {
    state ^= state << 13; state ^= state >> 17; state ^= state << 5;
    out[i] = (char)state;
  }
  return n;
}
static int noSleep(sqlite3_vfs *vfs, int microseconds) { (void)vfs; (void)microseconds; return 0; }
static int currentTime(sqlite3_vfs *vfs, double *out) { (void)vfs; *out = 2460000.0; return SQLITE_OK; }
static int currentTimeMs(sqlite3_vfs *vfs, sqlite3_int64 *out) { (void)vfs; *out = 212444640000000LL; return SQLITE_OK; }

static sqlite3_vfs memVfs = {
  2, sizeof(sqlite3_file), 1024, 0, "microcore-memory", 0,
  noOpen, noDelete, noAccess, fullPath,
  noDlOpen, noDlError, noDlSym, noDlClose,
  randomBytes, noSleep, currentTime, 0, currentTimeMs,
  0, 0, 0
};

int sqlite3_os_init(void) {
  return sqlite3_vfs_register(&memVfs, 1);
}
int sqlite3_os_end(void) { return SQLITE_OK; }
