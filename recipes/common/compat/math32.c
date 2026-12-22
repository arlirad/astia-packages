/* Math helpers for 32-bit x86.
 *
 * The i686 libc package exports no math functions yet (its libm.so is only
 * the empty alias), so the recipes that need a few of them compile this file
 * and link it into the target.  The implementations are portable C; the
 * accuracy is enough for the tools that use them (awk, jq, tmux).
 */

double fabs(double x)
{
    union { double d; unsigned long long u; } v = { x };

    v.u &= ~(1ULL << 63);

    return v.d;
}

double trunc(double x)
{
    if (x > -9223372036854775808.0 && x < 9223372036854775808.0)
        return (double)(long long)x;

    return x;
}

double floor(double x)
{
    double t = trunc(x);

    return t > x ? t - 1.0 : t;
}

double ceil(double x)
{
    double t = trunc(x);

    return t < x ? t + 1.0 : t;
}

double round(double x)
{
    return x >= 0.0 ? floor(x + 0.5) : ceil(x - 0.5);
}

double fmod(double x, double y)
{
    if (y == 0.0)
        return 0.0;

    return x - trunc(x / y) * y;
}

double modf(double x, double *iptr)
{
    double t = trunc(x);

    *iptr = t;

    return x - t;
}

double exp(double x)
{
    static const double ln2 = 0.69314718055994530942;
    static const double invln2 = 1.4426950408889634074;
    union { double d; unsigned long long u; } scale;
    double k = floor(x * invln2 + 0.5);
    double r = x - k * ln2;
    double term = 1.0;
    double sum = 1.0;
    long long exponent = (long long)k;
    int i;

    for (i = 1; i <= 18; i++) {
        term *= r / i;
        sum += term;
    }

    if (exponent > 1023)
        exponent = 1023;
    if (exponent < -1022)
        exponent = -1022;
    scale.u = (unsigned long long)(exponent + 1023) << 52;

    return sum * scale.d;
}

double frexp(double x, int *exponent)
{
    union { double d; unsigned long long u; } v = { x };
    int biased = (int)((v.u >> 52) & 0x7ff);

    if (biased == 0) {
        *exponent = 0;
        return x;
    }

    *exponent = biased - 1022;
    v.u = (v.u & ~(0x7ffULL << 52)) | (1022ULL << 52);

    return v.d;
}

double log10(double x)
{
    static const double ln2 = 0.69314718055994530942;
    static const double ln10 = 2.30258509299404568402;
    double m, z, term, sum;
    int exponent;
    int i;

    if (x <= 0.0)
        return 0.0;

    m = frexp(x, &exponent) * 2.0; /* [1, 2) */
    exponent -= 1;

    z = (m - 1.0) / (m + 1.0);
    term = z;
    sum = 0.0;

    for (i = 1; i <= 21; i += 2) {
        sum += term / i;
        term *= z * z;
    }

    return (2.0 * sum + exponent * ln2) / ln10;
}

double log(double x)
{
    static const double ln2 = 0.69314718055994530942;
    double m, z, term, sum;
    int exponent;
    int i;

    if (x <= 0.0)
        return 0.0;

    m = frexp(x, &exponent) * 2.0; /* [1, 2) */
    exponent -= 1;

    z = (m - 1.0) / (m + 1.0);
    term = z;
    sum = 0.0;

    for (i = 1; i <= 21; i += 2) {
        sum += term / i;
        term *= z * z;
    }

    return 2.0 * sum + exponent * ln2;
}

double sqrt(double x)
{
#if defined(__i386__)
    double result;

    __asm__("fsqrt" : "=t"(result) : "0"(x));

    return result;
#else
    /* Portable Newton iteration for non-x86 32-bit targets. */
    double result;
    int i;

    if (x <= 0.0)
        return 0.0;

    result = x > 1.0 ? x : 1.0;

    for (i = 0; i < 32; i++)
        result = 0.5 * (result + x / result);

    return result;
#endif
}

double pow(double x, double y)
{
    if (x <= 0.0)
        return x == 0.0 ? 0.0 : 1.0;

    return exp(y * log(x));
}

double log2(double x)
{
    return log(x) / 0.69314718055994530942;
}

double exp2(double x)
{
    return exp(x * 0.69314718055994530942);
}

static const double astia_pi = 3.14159265358979323846;

static double sin_kernel(double x)
{
    double term = x;
    double sum = x;
    double x2 = x * x;
    int i;

    for (i = 1; i <= 12; i++) {
        term *= -x2 / ((double)(2 * i) * (2 * i + 1));
        sum += term;
    }

    return sum;
}

static double cos_kernel(double x)
{
    double term = 1.0;
    double sum = 1.0;
    double x2 = x * x;
    int i;

    for (i = 1; i <= 12; i++) {
        term *= -x2 / ((double)(2 * i - 1) * (2 * i));
        sum += term;
    }

    return sum;
}

/* Quadrant-reduce x to [-pi/4, pi/4] and evaluate sin or cos there. */
static double reduce_kernel(double x, int want_cos)
{
    double half_pi = astia_pi / 2.0;
    double k = round(x / half_pi);
    double r = x - k * half_pi;
    long long quadrant = ((long long)k + (want_cos ? 1 : 0)) & 3;

    switch (quadrant) {
    case 0: return sin_kernel(r);
    case 1: return cos_kernel(r);
    case 2: return -sin_kernel(r);
    default: return -cos_kernel(r);
    }
}

double sin(double x)
{
    return reduce_kernel(x, 0);
}

double cos(double x)
{
    return reduce_kernel(x, 1);
}

double tan(double x)
{
    return sin(x) / cos(x);
}

double atan(double x)
{
    double sum;
    double term;
    double x2;
    int sign = 1;
    int i;

    if (x < 0.0) {
        x = -x;
        sign = -1;
    }

    if (x > 1.0) {
        double inner = atan(1.0 / x);

        return sign * (astia_pi / 2.0 - inner);
    }

    /* Two half-angle steps take |x| <= 1 below tan(pi/16). */
    x = x / (1.0 + sqrt(1.0 + x * x));
    x = x / (1.0 + sqrt(1.0 + x * x));

    x2 = x * x;
    term = x;
    sum = x;

    for (i = 1; i <= 15; i++) {
        term *= -x2;
        sum += term / (2 * i + 1);
    }

    return sign * 4.0 * sum;
}

double atan2(double y, double x)
{
    if (x > 0.0)
        return atan(y / x);

    if (x < 0.0)
        return atan(y / x) + (y >= 0.0 ? astia_pi : -astia_pi);

    if (y > 0.0)
        return astia_pi / 2.0;

    if (y < 0.0)
        return -astia_pi / 2.0;

    return 0.0;
}

double asin(double x)
{
    if (x <= -1.0)
        return -astia_pi / 2.0;
    if (x >= 1.0)
        return astia_pi / 2.0;

    return atan2(x, sqrt(1.0 - x * x));
}

double acos(double x)
{
    if (x <= -1.0)
        return astia_pi;
    if (x >= 1.0)
        return 0.0;

    return atan2(sqrt(1.0 - x * x), x);
}

double sinh(double x)
{
    double e = exp(x);

    return (e - 1.0 / e) / 2.0;
}

double cosh(double x)
{
    double e = exp(x);

    return (e + 1.0 / e) / 2.0;
}

double tanh(double x)
{
    double e = exp(2.0 * x);

    return (e - 1.0) / (e + 1.0);
}

double ldexp(double x, int exponent)
{
    union { double d; unsigned long long u; } scale;

    while (exponent > 1023) {
        x *= 0x1p1023;
        exponent -= 1023;
    }
    while (exponent < -1022) {
        x *= 0x1p-1022;
        exponent += 1022;
    }

    scale.u = (unsigned long long)(exponent + 1023) << 52;

    return x * scale.d;
}

double copysign(double x, double y)
{
    union { double d; unsigned long long u; } vx = { x }, vy = { y };

    vx.u = (vx.u & ~(1ULL << 63)) | (vy.u & (1ULL << 63));

    return vx.d;
}

double nextafter(double x, double y)
{
    union { double d; unsigned long long u; } vx = { x };

    if (x == y)
        return y;

    if (x == 0.0) {
        vx.u = 1;

        return y > 0.0 ? vx.d : -vx.d;
    }

    if ((y > x) == (x > 0.0))
        vx.u++;
    else
        vx.u--;

    return vx.d;
}

float fabsf(float x) { return (float) fabs((double) x); }
float floorf(float x) { return (float) floor((double) x); }
float ceilf(float x) { return (float) ceil((double) x); }
float roundf(float x) { return (float) round((double) x); }
float truncf(float x) { return (float) trunc((double) x); }
float fmodf(float x, float y) { return (float) fmod((double) x, (double) y); }

long lround(double x)
{
    return (long) round(x);
}

long lroundf(float x)
{
    return (long) round((double) x);
}

long lrint(double x)
{
    return (long) round(x);
}

/* The i686 libc does not export the stack protector failure hook either. */
void __stack_chk_fail(void)
{
    __builtin_trap();
}
