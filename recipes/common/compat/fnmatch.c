/* Byte-oriented fnmatch: *, ? and bracket expressions. */
#include "fnmatch.h"

#include <stddef.h>

static int match(const char* pattern, const char* string, int flags);

static int bracket(const char** pattern, char character, int flags) {
    const char* cursor = *pattern + 1; /* skip '[' */
    int         negate = 0;
    int         matched = 0;

    if (*cursor == '!' || *cursor == '^') {
        negate = 1;
        ++cursor;
    }

    for (;;) {
        if (*cursor == '\0')
            return -1;

        if (*cursor == ']' && cursor != *pattern + 1 + negate) {
            ++cursor;

            break;
        }

        char first = *cursor;

        if (first == '\\' && !(flags & FNM_NOESCAPE) && cursor[1] != '\0')
            first = *++cursor;

        ++cursor;

        if (cursor[0] == '-' && cursor[1] != ']' && cursor[1] != '\0') {
            char last = cursor[1];

            ++cursor;

            if (last == '\\' && !(flags & FNM_NOESCAPE) && cursor[1] != '\0')
                last = *++cursor;

            ++cursor;

            if (character >= first && character <= last)
                matched = 1;

            continue;
        }

        if (character == first)
            matched = 1;
    }

    *pattern = cursor;

    return negate ? !matched : matched;
}

static int match(const char* pattern, const char* string, int flags) {
    while (*pattern != '\0') {
        if (*pattern == '*') {
            while (*pattern == '*')
                ++pattern;

            if (*pattern == '\0')
                return 0;

            for (const char* cursor = string; ; ++cursor) {
                if (match(pattern, cursor, flags) == 0)
                    return 0;

                if (*cursor == '\0')
                    return FNM_NOMATCH;
            }
        }

        if (*string == '\0')
            return FNM_NOMATCH;

        if (*pattern == '?') {
            if (flags & FNM_PERIOD && *string == '.' &&
                (string[0] == '.' && (string[1] == '\0' || pattern[1] == '/')))
                return FNM_NOMATCH;

            ++pattern;
            ++string;

            continue;
        }

        if (*pattern == '[' && !(flags & FNM_NOESCAPE)) {
            const char* next = pattern;

            const int result = bracket(&next, *string, flags);

            if (result < 0) {
                /* Unterminated bracket: treat '[' literally. */
                if (*string != '[')
                    return FNM_NOMATCH;

                ++pattern;
                ++string;

                continue;
            }

            if (!result)
                return FNM_NOMATCH;

            pattern = next;
            ++string;

            continue;
        }

        if (*pattern == '\\' && !(flags & FNM_NOESCAPE) && pattern[1] != '\0')
            ++pattern;

        if (*pattern != *string)
            return FNM_NOMATCH;

        ++pattern;
        ++string;
    }

    return *string == '\0' ? 0 : FNM_NOMATCH;
}

int fnmatch(const char* pattern, const char* string, int flags) {
    return match(pattern, string, flags);
}
