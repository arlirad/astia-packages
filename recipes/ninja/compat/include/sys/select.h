#pragma once

#include_next <sys/select.h>

#include <signal.h>

#ifdef __cplusplus
extern "C" {
#endif

int pselect(int nfds, fd_set* readfds, fd_set* writefds, fd_set* exceptfds,
            const struct timespec* timeout, const sigset_t* sigmask);

#ifdef __cplusplus
}
#endif
