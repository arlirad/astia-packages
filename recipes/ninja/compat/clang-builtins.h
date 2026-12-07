#pragma once

/* libstdc++'s <cmath> probes the float/long-double builtins that this
 * clang/libstdc++ pairing does not expose under their suffixed names. */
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

#ifdef __cplusplus
extern "C" {
#endif

int getloadavg(double loadavg[], int nelem);

#ifdef __cplusplus
}
#endif
