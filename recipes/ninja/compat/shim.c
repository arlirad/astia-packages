#include <errno.h>
#include <sys/select.h>
#include <sys/time.h>

/* Ninja falls back to pselect() when ppoll() is unavailable.  Astia has
 * select(), so translate the const timespec without touching the caller's
 * timeout (pselect must not modify it). */
int pselect(int nfds, fd_set* readfds, fd_set* writefds, fd_set* exceptfds,
            const struct timespec* timeout, const sigset_t* sigmask) {
    struct timeval value;
    struct timeval* wait = NULL;

    (void) sigmask;

    if (timeout != NULL) {
        if (timeout->tv_sec < 0 || timeout->tv_nsec < 0 ||
            timeout->tv_nsec >= 1000000000L) {
            errno = EINVAL;

            return -1;
        }

        value.tv_sec  = timeout->tv_sec;
        value.tv_usec = timeout->tv_nsec / 1000;
        wait          = &value;
    }

    return select(nfds, readfds, writefds, exceptfds, wait);
}

/* The load average is a scheduling hint for -l; report it as unavailable. */
int getloadavg(double loadavg[], int nelem) {
    (void) loadavg;
    (void) nelem;

    return -1;
}
