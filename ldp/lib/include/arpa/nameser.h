#pragma once

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* Fixed DNS message header (RFC 1035 section 4.1.1). */
typedef struct {
    uint16_t id;

#if __BYTE_ORDER__ == __ORDER_LITTLE_ENDIAN__
    uint16_t rd : 1;
    uint16_t tc : 1;
    uint16_t aa : 1;
    uint16_t opcode : 4;
    uint16_t qr : 1;
    uint16_t rcode : 4;
    uint16_t cd : 1;
    uint16_t ad : 1;
    uint16_t unused : 1;
    uint16_t ra : 1;
#else
    uint16_t qr : 1;
    uint16_t opcode : 4;
    uint16_t aa : 1;
    uint16_t tc : 1;
    uint16_t rd : 1;
    uint16_t ra : 1;
    uint16_t unused : 1;
    uint16_t ad : 1;
    uint16_t cd : 1;
    uint16_t rcode : 4;
#endif

    uint16_t qdcount;
    uint16_t ancount;
    uint16_t nscount;
    uint16_t arcount;
} HEADER;

#define HFIXEDSZ 12
#define MAXDNAME 1025

#define T_A 1
#define T_NS 2
#define T_CNAME 5
#define T_SOA 6
#define T_PTR 12
#define T_MX 15
#define T_TXT 16
#define T_AAAA 28
#define T_SSHFP 44
#define T_RRSIG 46

#define C_IN 1

#define NOERROR 0
#define FORMERR 1
#define SERVFAIL 2
#define NXDOMAIN 3
#define NOTIMP 4
#define REFUSED 5

#define NS_QFIXEDSZ 4
#define NS_RRFIXEDSZ 10

#ifdef __cplusplus
}
#endif
