/* Astia libc: these exist but <string.h> does not declare them yet. */
#include_next <string.h>

#ifndef ASTIA_OVERLAY_STRING_H
#define ASTIA_OVERLAY_STRING_H

char* stpcpy(char* destination, const char* source);
char* stpncpy(char* destination, const char* source, size_t length);
char* strsignal(int signal);

#endif
