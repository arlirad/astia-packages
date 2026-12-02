/* The Astia net/if.h has no if_nametoindex; report "no such interface". */
#include_next <net/if.h>

#ifndef ASTIA_OVERLAY_NET_IF_H
#define ASTIA_OVERLAY_NET_IF_H

static inline unsigned int if_nametoindex(const char* name) {
    (void) name;

    return 0;
}

#endif
