#ifndef MICROCORE_STDIO_H
#define MICROCORE_STDIO_H
#include <stddef.h>
typedef struct microcore_FILE FILE;
#define EOF (-1)
int snprintf(char *, size_t, const char *, ...);
int vsnprintf(char *, size_t, const char *, __builtin_va_list);
#endif
