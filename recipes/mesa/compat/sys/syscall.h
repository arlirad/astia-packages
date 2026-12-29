#ifndef ASTIA_COMPAT_SYS_SYSCALL_H
#define ASTIA_COMPAT_SYS_SYSCALL_H
#include <astia/api/syscalls.h>
#include <stdarg.h>
#include <unistd.h>
#define SYS_gettid SYS_GETTID
#define SYS_kcmp 312
long syscall(long number, ...);
#endif
