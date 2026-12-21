/* GNU error() interface for the Astia libc.
 *
 * The 32-bit libc package does not ship <error.h> or the functions, so the
 * gnulib-based packages that expect them compile error.c from this directory.
 */
#ifndef ASTIA_COMPAT_ERROR_H
#define ASTIA_COMPAT_ERROR_H

#ifdef __cplusplus
extern "C" {
#endif

void error(int status, int errnum, const char *format, ...)
    __attribute__((format(printf, 3, 4)));

void error_at_line(int status, int errnum, const char *fname,
                   unsigned int lineno, const char *format, ...)
    __attribute__((format(printf, 5, 6)));

extern unsigned int error_message_count;
extern int error_one_per_line;
extern void (*error_print_progname)(void);

#ifdef __cplusplus
}
#endif

#endif
