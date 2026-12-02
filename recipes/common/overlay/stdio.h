/* Astia libc: these exist but <stdio.h> does not declare them yet. */
#include_next <stdio.h>

#ifndef ASTIA_OVERLAY_STDIO_H
#define ASTIA_OVERLAY_STDIO_H

int renameat(int olddirfd, const char* oldpath, int newdirfd, const char* newpath);
size_t __fpending(FILE* stream);

#endif
