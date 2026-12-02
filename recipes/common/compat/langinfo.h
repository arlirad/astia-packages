/* Minimal <langinfo.h> for the Astia libc.  The shim reports ASCII, so tools
 * that ask for CODESET take their single-byte path. */
#ifndef ASTIA_COMPAT_LANGINFO_H
#define ASTIA_COMPAT_LANGINFO_H

#include <stddef.h>

typedef int nl_item;

#define CODESET 14

char* nl_langinfo(nl_item item);

#endif
