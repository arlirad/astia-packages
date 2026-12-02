/* Minimal POSIX regex for the Astia libc: extended syntax without back
 * references, enough for the magic database's text patterns. */
#ifndef ASTIA_OVERLAY_REGEX_H
#define ASTIA_OVERLAY_REGEX_H

#include <stddef.h>

typedef struct {
    char* pattern;
    int   flags;
} regex_t;

typedef struct {
    int rm_so;
    int rm_eo;
} regmatch_t;

#define REG_EXTENDED 1
#define REG_ICASE 2
#define REG_NOSUB 4
#define REG_NEWLINE 8

#define REG_NOTBOL 1
#define REG_NOTEOL 2

#define REG_NOMATCH 1
#define REG_BADPAT 2
#define REG_ESPACE 12

int regcomp(regex_t* regex, const char* pattern, int flags);
int regexec(const regex_t* regex, const char* string, size_t count,
            regmatch_t matches[], int flags);
void regfree(regex_t* regex);
size_t regerror(int code, const regex_t* regex, char* buffer, size_t size);

#endif
