#pragma once

/*
 * Legacy interface addressing ABI.  The SIOC* requests are emulated by libc
 * over the netlink control socket; the kernel has no <net/if.h> path.
 */

#include <sys/socket.h>

#ifdef __cplusplus
extern "C" {
#endif

#define IFNAMSIZ 16

struct ifreq {
    char ifr_name[IFNAMSIZ];

    union {
        struct sockaddr ifr_addr;
        struct sockaddr ifr_netmask;
        short           ifr_flags;
        int             ifr_mtu;
        char            ifr_data[16];
    } ifr_ifru;
};

#define ifr_addr ifr_ifru.ifr_addr
#define ifr_netmask ifr_ifru.ifr_netmask
#define ifr_flags ifr_ifru.ifr_flags
#define ifr_mtu ifr_ifru.ifr_mtu
#define ifr_data ifr_ifru.ifr_data

#define SIOCGIFFLAGS 0x8913
#define SIOCSIFFLAGS 0x8914
#define SIOCGIFADDR 0x8915
#define SIOCSIFADDR 0x8916
#define SIOCGIFNETMASK 0x891b
#define SIOCSIFNETMASK 0x891c
#define SIOCGIFMTU 0x8921
#define SIOCSIFMTU 0x8922

#define IFF_UP 0x1
#define IFF_RUNNING 0x40

#ifdef __cplusplus
} /* extern "C" */
#endif
