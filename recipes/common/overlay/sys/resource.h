/* The Astia sys/resource.h lacks the saved-limit markers. */
#include_next <sys/resource.h>

#ifndef ASTIA_OVERLAY_SYS_RESOURCE_H
#define ASTIA_OVERLAY_SYS_RESOURCE_H

#ifndef RLIM_SAVED_MAX
#define RLIM_SAVED_MAX 0xfffffffffffffffeUL
#endif
#ifndef RLIM_SAVED_CUR
#define RLIM_SAVED_CUR 0xfffffffffffffffdUL
#endif

#endif
