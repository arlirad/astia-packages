#pragma once

#include <sys/types.h>

#ifdef __cplusplus
extern "C" {
#endif

struct statfs {
    long f_type;
    long f_bsize;
    fsblkcnt_t f_blocks;
    fsblkcnt_t f_bfree;
    fsblkcnt_t f_bavail;
    fsfilcnt_t f_files;
    fsfilcnt_t f_ffree;
    long f_fsid;
    long f_namelen;
    long f_frsize;
    long f_flags;
    long f_spare[4];
};

int statfs(const char* path, struct statfs* value);
int fstatfs(int fd, struct statfs* value);

#ifdef __cplusplus
}
#endif
