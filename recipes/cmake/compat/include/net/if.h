#pragma once
#include_next <net/if.h>
#ifdef __cplusplus
extern "C" {
#endif
unsigned if_nametoindex(const char* name);
char* if_indextoname(unsigned index, char* buffer);
#ifdef __cplusplus
}
#endif
