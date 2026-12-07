#pragma once

#include_next <unistd.h>

#ifdef __cplusplus
extern "C" {
#endif

int symlinkat(const char* target, int dirfd, const char* path);
int fchownat(int dirfd, const char* path, uid_t owner, gid_t group, int flags);

#ifdef __cplusplus
}
#endif
