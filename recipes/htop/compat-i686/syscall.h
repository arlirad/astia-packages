/* htop's Linux backend includes <syscall.h> for the raw ioprio/capget
 * calls.  The i686 libc has no raw syscall interface, so declare the entry
 * point and the i386 numbers here; syscall.c returns ENOSYS at runtime. */
#ifndef ASTIA_HTOP_SYSCALL_H
#define ASTIA_HTOP_SYSCALL_H

#define __NR_capget 184
#define __NR_ioprio_set 289
#define __NR_ioprio_get 290

#define SYS_capget __NR_capget
#define SYS_ioprio_set __NR_ioprio_set
#define SYS_ioprio_get __NR_ioprio_get

long syscall(long number, ...);

#endif
