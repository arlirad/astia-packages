/* Astia has no raw syscall entry point.  htop uses it only for the optional
 * ioprio and capability queries, which degrade gracefully on -1. */
#include <errno.h>

long
syscall(long number, ...)
{
    (void) number;
    errno = ENOSYS;

    return -1;
}
