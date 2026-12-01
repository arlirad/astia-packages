#pragma once

#define HUGE_VAL (__builtin_inf())
#define INFINITY (__builtin_inf())
#define isinf(value) __builtin_isinf(value)

double fabs(double value);
double floor(double value);
double ceil(double value);
double sqrt(double value);
double pow(double base, double exponent);
double sin(double value);
double cos(double value);
double tan(double value);
double log(double value);
double exp(double value);
double fmod(double numerator, double denominator);
double ldexp(double value, int exponent);
