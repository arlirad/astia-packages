/* Fallback POSIX time-zone globals for Astia libc, which does not provide
 * them.  Astia ships no zoneinfo database, so UTC is the only sane default. */
#include <time.h>

#ifndef ASTIA_HAS_TZ
long timezone = 0;
int daylight = 0;
char *tzname[2] = { (char *)"UTC", (char *)"UTC" };
#endif
