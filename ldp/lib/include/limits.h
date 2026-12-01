#pragma once

#ifndef PATH_MAX
#define PATH_MAX 4096
#endif
#define NAME_MAX 255
/* Mirrors ASTIA_IOV_MAX in <astia/api/aio.h>: the kernel refuses a
   readv/writev list past this many entries whole with EINVAL. */
#define IOV_MAX 128
#define ARG_MAX 131072
#define OPEN_MAX 64
#define LONG_MAX 0x7fffffffffffffffL
#define LONG_MIN (-LONG_MAX - 1L)
#define ULONG_MAX 0xffffffffffffffffUL
#define SSIZE_MAX 0x7fffffffffffffffL
#define LLONG_MAX 0x7fffffffffffffffLL
#define LLONG_MIN (-LLONG_MAX - 1LL)
#define ULLONG_MAX 0xffffffffffffffffULL
#define INT_MAX 0x7fffffff
#define INT_MIN (-INT_MAX - 1)
#ifndef PTHREAD_STACK_MIN
#define PTHREAD_STACK_MIN (16 * 1024)
#endif
