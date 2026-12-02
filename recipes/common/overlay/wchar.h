/* Astia libc: putwc is missing from <wchar.h>. */
#include_next <wchar.h>

#include <stdio.h>

#ifndef ASTIA_OVERLAY_WCHAR_H
#define ASTIA_OVERLAY_WCHAR_H

wint_t putwc(wchar_t wc, FILE* stream);

#endif
