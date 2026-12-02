/* The Astia <unistd.h> has no chown family; <sys/stat.h> declares them. */
#include_next <unistd.h>

#ifndef ASTIA_OVERLAY_UNISTD_H
#define ASTIA_OVERLAY_UNISTD_H

int chown(const char* path, uid_t owner, gid_t group);
int fchown(int fd, uid_t owner, gid_t group);
int lchown(const char* path, uid_t owner, gid_t group);

#endif
