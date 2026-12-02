/* The Astia math.h lacks the C99 comparison macros. */
#include_next <math.h>

#ifndef ASTIA_OVERLAY_MATH_H
#define ASTIA_OVERLAY_MATH_H

#ifndef isunordered
#define isunordered(x, y) __builtin_isunordered((x), (y))
#endif
#ifndef isgreater
#define isgreater(x, y) __builtin_isgreater((x), (y))
#endif
#ifndef isgreaterequal
#define isgreaterequal(x, y) __builtin_isgreaterequal((x), (y))
#endif
#ifndef isless
#define isless(x, y) __builtin_isless((x), (y))
#endif
#ifndef islessequal
#define islessequal(x, y) __builtin_islessequal((x), (y))
#endif
#ifndef islessgreater
#define islessgreater(x, y) __builtin_islessgreater((x), (y))
#endif

#endif
