#define _GNU_SOURCE
#include <dirent.h>
#include <errno.h>
#include <grp.h>
#include <net/if.h>
#include <sys/stat.h>
#include <fcntl.h>
#include <string.h>
#include <time.h>
#include <sys/statfs.h>
#include <sys/statvfs.h>
#include <dlfcn.h>
#include <stdlib.h>

time_t timegm(struct tm* value) {
    static const int days_before_month[12] = {0, 31, 59, 90, 120, 151,
                                              181, 212, 243, 273, 304, 334};
    long long year = value->tm_year + 1900;
    long long month = value->tm_mon;
    long long day = value->tm_mday;
    long long days = (year - 1970) * 365 + (year - 1969) / 4;
    days -= (year - 1901) / 100;
    days += (year - 1601) / 400;
    days += days_before_month[month];
    if (month > 1 && ((year % 4 == 0 && year % 100 != 0) || year % 400 == 0))
        days += 1;
    days += day - 1;
    value->tm_wday = (int) ((days + 4) % 7);
    value->tm_yday = (int) (days - ((year - 1970) * 365 + (year - 1969) / 4 -
                                    (year - 1901) / 100 + (year - 1601) / 400 +
                                    (month > 1 && ((year % 4 == 0 && year % 100 != 0) ||
                                                   year % 400 == 0) ? 1 : 0)));
    return (time_t) (days * 86400 + value->tm_hour * 3600 + value->tm_min * 60 +
                     value->tm_sec);
}

int futimens(int fd, const struct timespec times[2]) {
    struct timeval value[2];

    if (times != NULL) {
        value[0].tv_sec  = times[0].tv_sec;
        value[0].tv_usec = times[0].tv_nsec / 1000;
        value[1].tv_sec  = times[1].tv_sec;
        value[1].tv_usec = times[1].tv_nsec / 1000;
    }

    return futimes(fd, times != NULL ? value : NULL);
}

int futimesat(int dirfd, const char* path, const struct timeval times[2]) {
    struct timespec value[2];

    if (times != NULL) {
        value[0].tv_sec  = times[0].tv_sec;
        value[0].tv_nsec = times[0].tv_usec * 1000;
        value[1].tv_sec  = times[1].tv_sec;
        value[1].tv_nsec = times[1].tv_usec * 1000;
    }

    return utimensat(dirfd, path, times != NULL ? value : NULL, 0);
}

int lutimes(const char* path, const struct timeval times[2]) {
    struct timespec value[2];

    if (times != NULL) {
        value[0].tv_sec  = times[0].tv_sec;
        value[0].tv_nsec = times[0].tv_usec * 1000;
        value[1].tv_sec  = times[1].tv_sec;
        value[1].tv_nsec = times[1].tv_usec * 1000;
    }

    return utimensat(AT_FDCWD, path, times != NULL ? value : NULL,
                     AT_SYMLINK_NOFOLLOW);
}

int getgrgid_r(gid_t gid, struct group* group, char* buffer, size_t length,
               struct group** result) {
    struct group* found = getgrgid(gid);

    if (found == NULL) {
        *result = NULL;

        return 0;
    }

    const size_t name_length = strlen(found->gr_name) + 1;

    if (name_length > length)
        return ERANGE;

    memcpy(buffer, found->gr_name, name_length);

    *group        = *found;
    group->gr_name = buffer;
    *result        = group;

    return 0;
}


int getgrnam_r(const char* name, struct group* group, char* buffer, size_t length,
               struct group** result) {
    struct group* found = getgrnam(name);

    if (found == NULL) {
        *result = NULL;

        return 0;
    }

    const size_t name_length = strlen(found->gr_name) + 1;

    if (name_length > length)
        return ERANGE;

    memcpy(buffer, found->gr_name, name_length);

    *group         = *found;
    group->gr_name = buffer;
    *result         = group;

    return 0;
}

int mknod(const char* path, mode_t mode, dev_t device) {
    (void) path;
    (void) mode;
    (void) device;

    errno = ENOSYS;

    return -1;
}

int lchmod(const char* path, mode_t mode) {
    (void) path;
    (void) mode;

    errno = EOPNOTSUPP;

    return -1;
}


int _get_timezone(long* seconds) {
    if (seconds == NULL)
        return 22;

    *seconds = 0;

    return 0;
}

int _get_dstbias(long* seconds) {
    if (seconds == NULL)
        return 22;

    *seconds = 0;

    return 0;
}

long timezone = 0;
int daylight = 0;


unsigned if_nametoindex(const char* name) {
    (void) name;

    return 0;
}


char* if_indextoname(unsigned index, char* buffer) {
    (void) index;
    (void) buffer;

    errno = ENOSYS;

    return NULL;
}


int statfs(const char* path, struct statfs* value) {
    struct statvfs info;

    if (value == NULL) {
        errno = EFAULT;

        return -1;
    }

    if (statvfs(path, &info) != 0)
        return -1;

    *value = (struct statfs){0};
    value->f_bsize = (long) info.f_bsize;
    value->f_blocks = info.f_blocks;
    value->f_bfree = info.f_bfree;
    value->f_bavail = info.f_bavail;
    value->f_files = info.f_files;
    value->f_ffree = info.f_ffree;
    value->f_frsize = (long) info.f_frsize;
    value->f_namelen = (long) info.f_namemax;

    return 0;
}

int fstatfs(int fd, struct statfs* value) {
    struct statvfs info;

    if (value == NULL) {
        errno = EFAULT;

        return -1;
    }

    if (fstatvfs(fd, &info) != 0)
        return -1;

    *value = (struct statfs){0};
    value->f_bsize = (long) info.f_bsize;
    value->f_blocks = info.f_blocks;
    value->f_bfree = info.f_bfree;
    value->f_bavail = info.f_bavail;
    value->f_files = info.f_files;
    value->f_ffree = info.f_ffree;
    value->f_frsize = (long) info.f_frsize;
    value->f_namelen = (long) info.f_namemax;

    return 0;
}


int scandir(const char* path, struct dirent*** namelist,
            int (*filter)(const struct dirent*),
            int (*compare)(const struct dirent**, const struct dirent**)) {
    (void) path;
    (void) namelist;
    (void) filter;
    (void) compare;

    errno = ENOSYS;

    return -1;
}


long long atoll(const char* nptr) {
    return strtoll(nptr, NULL, 10);
}


/* Astia runs a single static image, so there is no dynamic loader to hand
 * out handles.  CMake's DynamicLoader only probes for optional modules. */

void* dlopen(const char* file, int mode) {
    (void) file;
    (void) mode;

    return NULL;
}


int dlclose(void* handle) {
    (void) handle;

    return -1;
}


void* dlsym(void* handle, const char* name) {
    (void) handle;
    (void) name;

    return NULL;
}


char* dlerror(void) {
    static char message[] = "dynamic loading is not supported";

    return message;
}
