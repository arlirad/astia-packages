#include <astia/api/syscalls.h>
#include <errno.h>
#include <math.h>
#include <pthread.h>
#include <sched.h>
#include <stdarg.h>
#include <time.h>
#include <unistd.h>
#include "sys/syscall.h"

long
lrintf(float x)
{
   return lrint((double)x);
}

float
rintf(float x)
{
   return (float)rint((double)x);
}

int
sched_getcpu(void)
{
   return -1;
}

int
pthread_setname_np(pthread_t thread, const char *name)
{
   (void)thread;
   (void)name;
   return 0;
}

int
pthread_getcpuclockid(pthread_t thread, clockid_t *cid)
{
   (void)thread;
   if (cid)
      *cid = CLOCK_MONOTONIC;
   return 0;
}

long
syscall(long number, ...)
{
   va_list ap;
   va_start(ap, number);
   switch (number) {
   case SYS_GETTID:
      va_end(ap);
      return gettid();
   default:
      va_end(ap);
      errno = ENOSYS;
      return -1;
   }
}
