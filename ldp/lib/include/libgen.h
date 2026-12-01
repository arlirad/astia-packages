#pragma once

/*
 * <libgen.h> — POSIX pathname component functions.
 *
 * Both functions may modify their argument: they truncate the string in place
 * and return a pointer into it, or a pointer to a static "." / "/" for the
 * cases POSIX defines that way.
 */

#ifdef __cplusplus
extern "C" {
#endif

char* basename(char* path);
char* dirname(char* path);

#ifdef __cplusplus
}
#endif
