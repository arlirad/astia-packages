#pragma once
#define __builtin_isnanf __builtin_isnan
#define __builtin_isnanl __builtin_isnan
#define __builtin_isinff __builtin_isinf
#define __builtin_isinfl __builtin_isinf
#define __builtin_isfinitef __builtin_isfinite
#define __builtin_isfinitel __builtin_isfinite
#define __builtin_isnormalf __builtin_isnormal
#define __builtin_isnormall __builtin_isnormal
#define __builtin_signbitf __builtin_signbit
#define __builtin_signbitl __builtin_signbit

/* libc 0.1.x does not ship atoll yet; libstdc++'s <cstdlib> exposes it as
 * soon as the C99 stdlib feature macros are enabled, so declare it before
 * any header is processed. */
#ifdef __cplusplus
extern "C" {
#endif
long long atoll(const char* nptr);
#ifdef __cplusplus
}
#endif
