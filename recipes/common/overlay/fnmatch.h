/* Minimal <fnmatch.h> for the Astia libc (which has no fnmatch). */
#ifndef ASTIA_OVERLAY_FNMATCH_H
#define ASTIA_OVERLAY_FNMATCH_H

#define FNM_PATHNAME 0x01
#define FNM_NOESCAPE 0x02
#define FNM_PERIOD 0x04
#define FNM_NOMATCH 1

int fnmatch(const char* pattern, const char* string, int flags);

#endif
