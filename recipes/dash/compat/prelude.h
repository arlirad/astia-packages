/* Declarations for the shims in dash_compat.c, force-included while dash is
 * compiled. */
#ifndef ASTIA_DASH_PRELUDE_H
#define ASTIA_DASH_PRELUDE_H

#include <stddef.h>
#include <stdio.h>

#include "alloca.h"
#include <sys/resource.h>
#include <sys/types.h>

char* stpcpy(char* destination, const char* source);
char* stpncpy(char* destination, const char* source, size_t length);
pid_t vfork(void);
pid_t wait3(int* status, int options, struct rusage* usage);
char* strsignal(int signal);

#endif
