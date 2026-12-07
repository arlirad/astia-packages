#pragma once
#include_next <dirent.h>
#ifdef __cplusplus
extern "C" {
#endif
int scandir(const char* path, struct dirent*** namelist,
            int (*filter)(const struct dirent*),
            int (*compare)(const struct dirent**, const struct dirent**));
#ifdef __cplusplus
}
#endif
