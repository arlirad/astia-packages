/* Extra C99 math functions for the i686 CPython build.
 *
 * The i686 libc package exports no math functions yet; the recipe links
 * common/compat/math32.c for the ordinary ones and this file for the C99
 * functions CPython's configure insists on.  The implementations are the
 * standard identities on top of exp()/log()/sqrt(); accuracy is enough for
 * a bring-up interpreter. */

#include <math.h>

double expm1(double x)
{
    if (x == 0.0)
        return x;
    return exp(x) - 1.0;
}

double log1p(double x)
{
    return log(1.0 + x);
}

double acosh(double x)
{
    return log(x + sqrt(x * x - 1.0));
}

double asinh(double x)
{
    double a = x < 0.0 ? -x : x;
    double r = log(a + sqrt(a * a + 1.0));

    return x < 0.0 ? -r : r;
}

double atanh(double x)
{
    return 0.5 * log((1.0 + x) / (1.0 - x));
}

/* Abramowitz & Stegun 7.1.26: |error| < 1.5e-7. */
double erf(double x)
{
    static const double p = 0.3275911;
    static const double a1 = 0.254829592;
    static const double a2 = -0.284496736;
    static const double a3 = 1.421413741;
    static const double a4 = -1.453152027;
    static const double a5 = 1.061405429;
    double sign = x < 0.0 ? -1.0 : 1.0;
    double ax = x < 0.0 ? -x : x;
    double t = 1.0 / (1.0 + p * ax);
    double poly = ((((a5 * t + a4) * t + a3) * t + a2) * t + a1) * t;

    return sign * (1.0 - poly * exp(-ax * ax));
}

double erfc(double x)
{
    return 1.0 - erf(x);
}

double hypot(double x, double y)
{
    return sqrt(x * x + y * y);
}

double cbrt(double x)
{
    double a = x < 0.0 ? -x : x;
    double r;
    int i;

    if (a == 0.0)
        return x;

    r = a > 1.0 ? a : 1.0;
    for (i = 0; i < 64; i++)
        r = (2.0 * r + a / (r * r)) / 3.0;

    return x < 0.0 ? -r : r;
}

double fma(double x, double y, double z)
{
    return x * y + z;
}

double fmax(double x, double y)
{
    if (x != x)
        return y;
    if (y != y)
        return x;
    return x > y ? x : y;
}

double fmin(double x, double y)
{
    if (x != x)
        return y;
    if (y != y)
        return x;
    return x < y ? x : y;
}
