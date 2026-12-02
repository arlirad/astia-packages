/* Astia libc: these exist but <unistd.h> does not declare them yet. */
#include_next <unistd.h>

#ifndef ASTIA_OVERLAY_UNISTD_H
#define ASTIA_OVERLAY_UNISTD_H

int chown(const char* path, uid_t owner, gid_t group);
int fchown(int fd, uid_t owner, gid_t group);
int lchown(const char* path, uid_t owner, gid_t group);
int usleep(unsigned int microseconds);

#endif
