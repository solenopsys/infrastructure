#ifndef MICROCORE_STDLIB_H
#define MICROCORE_STDLIB_H
#include <stddef.h>
void *malloc(size_t);
void *calloc(size_t, size_t);
void *realloc(void *, size_t);
void free(void *);
long strtol(const char *, char **, int);
long long strtoll(const char *, char **, int);
double strtod(const char *, char **);
int atoi(const char *);
void qsort(void *, size_t, size_t, int (*)(const void *, const void *));
#endif
