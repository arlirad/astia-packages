#pragma once
#include_next <sys/stat.h>
#include <sys/time.h>
#ifdef __cplusplus
extern "C" {
#endif
int futimens(int fd, const struct timespec times[2]);
int futimesat(int dirfd, const char* path, const struct timeval times[2]);
int lutimes(const char* path, const struct timeval times[2]);
int mknod(const char* path, mode_t mode, dev_t device);
int lchmod(const char* path, mode_t mode);
#ifdef __cplusplus
}
#endif
