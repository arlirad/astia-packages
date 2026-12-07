#pragma once
#include_next <grp.h>
#ifdef __cplusplus
extern "C" {
#endif
int getgrgid_r(gid_t gid, struct group* group, char* buffer, size_t length,
               struct group** result);
int getgrnam_r(const char* name, struct group* group, char* buffer, size_t length,
               struct group** result);
#ifdef __cplusplus
}
#endif
