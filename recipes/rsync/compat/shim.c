#include <errno.h>
#include <fcntl.h>
#include <unistd.h>
#include <sys/stat.h>
#include <sys/time.h>

int lutimes(const char* path, const struct timeval times[2]) {
    struct timespec value[2];

    if (times != NULL) {
        value[0].tv_sec  = times[0].tv_sec;
        value[0].tv_nsec = times[0].tv_usec * 1000;
        value[1].tv_sec  = times[1].tv_sec;
        value[1].tv_nsec = times[1].tv_usec * 1000;
    }

    return utimensat(AT_FDCWD, path, times != NULL ? value : 0, AT_SYMLINK_NOFOLLOW);
}

int symlinkat(const char* target, int dirfd, const char* path) {
    if (dirfd != AT_FDCWD) {
        errno = ENOTSUP;

        return -1;
    }

    return symlink(target, path);
}

int fchownat(int dirfd, const char* path, uid_t owner, gid_t group, int flags) {
    if (dirfd != AT_FDCWD) {
        errno = ENOTSUP;

        return -1;
    }

    if ((flags & AT_SYMLINK_NOFOLLOW) != 0)
        return lchown(path, owner, group);

    return chown(path, owner, group);
}

int fchmodat(int dirfd, const char* path, mode_t mode, int flags) {
    if (dirfd != AT_FDCWD || (flags & AT_SYMLINK_NOFOLLOW) != 0) {
        errno = ENOTSUP;

        return -1;
    }

    return chmod(path, mode);
}

int mknod(const char* path, mode_t mode, dev_t device) {
    (void) path;
    (void) mode;
    (void) device;

    errno = ENOSYS;

    return -1;
}
