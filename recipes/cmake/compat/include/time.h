#pragma once
#include_next <time.h>
#ifdef __cplusplus
extern "C" {
#endif
time_t timegm(struct tm* value);
extern long timezone;
extern int daylight;
int _get_timezone(long* seconds);
int _get_dstbias(long* seconds);
#ifdef __cplusplus
}
#endif
