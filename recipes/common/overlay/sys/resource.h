/* The Astia sys/resource.h lacks the saved-limit markers. */
#include_next <sys/resource.h>

#ifndef ASTIA_OVERLAY_SYS_RESOURCE_H
#define ASTIA_OVERLAY_SYS_RESOURCE_H

#ifndef PRIO_PROCESS
#define PRIO_PROCESS 0
#endif

int setpriority(int which, int who, int priority);

#ifndef RLIM_SAVED_MAX
#define RLIM_SAVED_MAX 0xfffffffffffffffeUL
#endif
#ifndef RLIM_SAVED_CUR
#define RLIM_SAVED_CUR 0xfffffffffffffffdUL
#endif

#endif
