/* The Astia stdlib has rand()/srand() but not the random() family. */
#include_next <stdlib.h>

#ifndef ASTIA_OVERLAY_STDLIB_H
#define ASTIA_OVERLAY_STDLIB_H

long random(void);
void srandom(unsigned int seed);

#endif
