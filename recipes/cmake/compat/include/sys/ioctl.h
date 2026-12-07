#pragma once

#include_next <sys/ioctl.h>

#ifndef FIONBIO
#define FIONBIO 0x5421UL
#endif
#ifndef FIOCLEX
#define FIOCLEX 0x5451UL
#endif
#ifndef FIONCLEX
#define FIONCLEX 0x5450UL
#endif
