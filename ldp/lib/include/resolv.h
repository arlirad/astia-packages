#pragma once

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* Resolver state shared with the BSD resolver ABI.  The stub resolver reads
 * /etc/resolv.yaml, then falls back to 1.1.1.1 and 1.0.0.1.  A records are
 * queried over UDP. */
#define RES_INIT 0x0001
#define RES_DEBUG 0x0002
#define RES_USE_DNSSEC 0x0004
#define RES_USE_EDNS0 0x0010

struct __res_state {
    unsigned int options;
};

extern struct __res_state _res;

int res_init(void);
int res_query(const char* name, int dns_class, int dns_type, unsigned char* answer,
              int answer_length);
int dn_expand(const unsigned char* message, const unsigned char* message_end,
              const unsigned char* compressed, char* destination, int destination_length);

#ifdef __cplusplus
}
#endif
