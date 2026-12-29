#include "wayland_compat.h"
#include <limits.h>
int ppoll(struct pollfd* fds, nfds_t nfds, const struct timespec* timeout, const sigset_t* mask) {
    (void) mask;
    int ms = -1;
    if (timeout) {
        long long value = (long long) timeout->tv_sec * 1000 +
                          (timeout->tv_nsec + 999999) / 1000000;
        ms = value > INT_MAX ? INT_MAX : (int) value;
    }
    return poll(fds, nfds, ms);
}
