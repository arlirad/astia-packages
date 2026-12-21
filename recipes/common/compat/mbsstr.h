/* mbsstr() is compiled from gnulib but its declaration lives in gnulib's
 * generated <string.h>, which the i686 build does not put on the include
 * path.  Declare it here for the packages that call it. */
#ifndef ASTIA_COMPAT_MBSSTR_H
#define ASTIA_COMPAT_MBSSTR_H

char *mbsstr(const char *haystack, const char *needle);

#endif
