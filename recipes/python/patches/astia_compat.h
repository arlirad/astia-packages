/* Compatibility shims for building CPython against Astia libc.
 * Astia's <wchar.h> does not declare the wide numeric conversions. */
#ifndef ASTIA_COMPAT_H
#define ASTIA_COMPAT_H

#include <wchar.h>
#include <stdlib.h>

/* CPython uses wcstol() only to parse short ASCII option values.  Convert the
 * ASCII prefix to a narrow string and defer to strtol(); map endptr back. */
static inline long astia_wcstol(const wchar_t *nptr, wchar_t **endptr, int base)
{
    char buf[128];
    size_t i;
    for (i = 0; i + 1 < sizeof(buf) && nptr[i] != 0 &&
                nptr[i] >= 0 && nptr[i] < 128; i++)
        buf[i] = (char)nptr[i];
    buf[i] = '\0';
    char *end = 0;
    long v = strtol(buf, &end, base);
    if (endptr)
        *endptr = (wchar_t *)(nptr + (end - buf));
    return v;
}
#define wcstol astia_wcstol


/* POSIX time-zone globals: Astia libc omits them; astia_compat.c defines
 * UTC defaults. */
#include <time.h>
#ifndef ASTIA_HAS_TZ
extern long timezone;
extern int daylight;
extern char *tzname[2];
#endif


/* C11 aligned_alloc(): Astia libc provides posix_memalign() instead. */
#include <stddef.h>
static inline void *astia_aligned_alloc(size_t alignment, size_t size)
{
    void *p = 0;
    if (posix_memalign(&p, alignment, size) != 0)
        return 0;
    return p;
}
#define aligned_alloc astia_aligned_alloc


/* Type definitions CPython modules expect the platform headers to provide:
 * fd_set (selectmodule) and struct iovec (Astia's sys/socket.h only
 * forward-declares it). */
#include <sys/select.h>
#include <sys/uio.h>

#endif /* ASTIA_COMPAT_H */
