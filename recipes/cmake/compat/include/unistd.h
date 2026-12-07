#pragma once

#include_next <unistd.h>

/* libuv only asks for a buffer hint and falls back to 4096 when sysconf()
 * rejects the name, so the constants are all it needs. */
#ifndef _SC_GETGR_R_SIZE_MAX
#define _SC_GETGR_R_SIZE_MAX 69
#endif
#ifndef _SC_GETPW_R_SIZE_MAX
#define _SC_GETPW_R_SIZE_MAX 70
#endif
