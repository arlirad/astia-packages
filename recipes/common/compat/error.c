/* GNU error() interface for the Astia libc.  See error.h. */
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "error.h"

/* gnulib's progname module defines this; stay optional for packages that
 * do not link it. */
extern const char *program_name __attribute__((weak));

unsigned int error_message_count = 0;
int error_one_per_line = 0;
void (*error_print_progname)(void) = NULL;

static void
print_program_name(void)
{
    if (error_print_progname)
        error_print_progname();
    else {
        fflush(stdout);
        fprintf(stderr, "%s: ", program_name ? program_name : "program");
    }
}

static void
report(int status, int errnum, const char *format, va_list args)
{
    vfprintf(stderr, format, args);

    if (errnum)
        fprintf(stderr, ": %s", strerror(errnum));

    fputc('\n', stderr);
    fflush(stderr);
    error_message_count++;

    if (status)
        exit(status);
}

void
error(int status, int errnum, const char *format, ...)
{
    va_list args;

    print_program_name();
    va_start(args, format);
    report(status, errnum, format, args);
    va_end(args);
}

void
error_at_line(int status, int errnum, const char *fname, unsigned int lineno,
              const char *format, ...)
{
    static const char *last_fname;
    static unsigned int last_lineno;
    va_list args;

    if (error_one_per_line) {
        if (last_fname == fname && last_lineno == lineno)
            return;
        last_fname = fname;
        last_lineno = lineno;
    }

    print_program_name();
    fprintf(stderr, "%s:%u: ", fname, lineno);
    va_start(args, format);
    report(status, errnum, format, args);
    va_end(args);
}
