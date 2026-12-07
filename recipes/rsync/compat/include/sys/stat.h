#pragma once

#include_next <sys/stat.h>

#include <sys/time.h>

#ifdef __cplusplus
extern "C" {
#endif

int lutimes(const char* path, const struct timeval times[2]);
int mknod(const char* path, mode_t mode, dev_t device);
int fchmodat(int dirfd, const char* path, mode_t mode, int flags);

#ifdef __cplusplus
}
#endif
