#ifndef ASTIA_MESA_COMPAT_H
#define ASTIA_MESA_COMPAT_H
#include <math.h>
#include <pthread.h>
#include <sched.h>
#include <time.h>
#include <sys/types.h>
#ifdef __cplusplus
extern "C" {
#endif
long lrintf(float);
float rintf(float);
int sched_getcpu(void);
int pthread_setname_np(pthread_t, const char *);
int pthread_getcpuclockid(pthread_t, clockid_t *);
long syscall(long, ...);
#ifdef __cplusplus
}
#endif
#endif
