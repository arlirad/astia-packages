/* The Astia libc has no <alloca.h>; dash uses alloca() from the parser. */
#ifndef ASTIA_COMPAT_ALLOCA_H
#define ASTIA_COMPAT_ALLOCA_H

#define alloca(size) __builtin_alloca(size)

#endif
