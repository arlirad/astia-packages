#pragma once
#include <poll.h>
#include <signal.h>
#include <time.h>
#ifdef __cplusplus
extern "C" {
#endif
int ppoll(struct pollfd* fds, nfds_t nfds, const struct timespec* timeout, const sigset_t* mask);
#ifdef __cplusplus
}
#endif
