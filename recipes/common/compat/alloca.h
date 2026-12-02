/* The Astia libc has no <alloca.h>; use the compiler builtin. */
#ifndef ASTIA_COMPAT_ALLOCA_H
#define ASTIA_COMPAT_ALLOCA_H

#define alloca(size) __builtin_alloca(size)

#endif
