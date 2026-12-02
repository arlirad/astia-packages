/* POSIX declares renameat() in <stdio.h>; the Astia libc keeps it in
 * <unistd.h>, so forward it here until the header catches up. */
#include_next <stdio.h>

#ifndef ASTIA_OVERLAY_STDIO_H
#define ASTIA_OVERLAY_STDIO_H

int renameat(int olddirfd, const char* old_path, int newdirfd, const char* new_path);

#endif
