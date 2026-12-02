/* Stub POSIX regex for the Astia libc.  The magic database keeps working for
 * string and numeric tests; regex-based rules simply never match. */
#include "regex.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

int regcomp(regex_t* regex, const char* pattern, int flags) {
    regex->pattern = strdup(pattern != NULL ? pattern : "");
    regex->flags   = flags;

    return regex->pattern != NULL ? 0 : REG_ESPACE;
}

int regexec(const regex_t* regex, const char* string, size_t count,
            regmatch_t matches[], int flags) {
    (void) regex;
    (void) string;
    (void) count;
    (void) matches;
    (void) flags;

    return REG_NOMATCH;
}

void regfree(regex_t* regex) {
    free(regex->pattern);

    regex->pattern = NULL;
}

size_t regerror(int code, const regex_t* regex, char* buffer, size_t size) {
    (void) regex;

    const char* message = code == REG_NOMATCH ? "no match" : "regex error";

    if (buffer != NULL && size != 0)
        snprintf(buffer, size, "%s", message);

    return strlen(message) + 1;
}
