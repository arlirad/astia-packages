/* Minimal <linux/capability.h> for the i686 htop build.  The i686 libc
 * package does not ship the kernel uapi headers; htop only needs the v3
 * capget structures. */
#ifndef ASTIA_HTOP_LINUX_CAPABILITY_H
#define ASTIA_HTOP_LINUX_CAPABILITY_H

#include <stdint.h>

#define _LINUX_CAPABILITY_VERSION_3 0x20080522

struct __user_cap_header_struct {
    uint32_t version;
    int pid;
};

struct __user_cap_data_struct {
    uint32_t effective;
    uint32_t permitted;
    uint32_t inheritable;
};

#endif
