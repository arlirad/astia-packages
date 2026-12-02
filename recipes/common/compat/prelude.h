/* Force-included declarations for the shims in shims.c and optreset.c. */
#ifndef ASTIA_COMPAT_PRELUDE_H
#define ASTIA_COMPAT_PRELUDE_H

/* gnulib headers refuse to load before config.h; this file is force-included
 * ahead of everything, so pull config.h in first when the build has one. */
#ifdef HAVE_CONFIG_H
#include "config.h"
#endif

#include <stddef.h>
#include <stdio.h>
#include <sys/resource.h>
#include <wchar.h>
#include <sys/types.h>

#include "alloca.h"

char* stpcpy(char* destination, const char* source);
char* stpncpy(char* destination, const char* source, size_t length);
pid_t vfork(void);
pid_t wait3(int* status, int options, struct rusage* usage);
char* strsignal(int signal);
long random(void);
void srandom(unsigned int seed);
int usleep(unsigned int microseconds);
int chown(const char* path, uid_t owner, gid_t group);
size_t __fpending(FILE* stream);
int fchown(int fd, uid_t owner, gid_t group);
int lchown(const char* path, uid_t owner, gid_t group);
int renameat(int olddirfd, const char* oldpath, int newdirfd, const char* newpath);
wint_t putwc(wchar_t wc, FILE* stream);
char* nl_langinfo(int item);

#endif
