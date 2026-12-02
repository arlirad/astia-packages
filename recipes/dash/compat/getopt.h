/* Minimal <getopt.h> for the Astia libc: it implements getopt() and its
 * globals but does not ship the header.  dash also assigns optreset (the BSD
 * extension) in its history builtin, so declare it here and define it in
 * optreset.c. */
#ifndef ASTIA_COMPAT_GETOPT_H
#define ASTIA_COMPAT_GETOPT_H

extern char* optarg;
extern int   opterr;
extern int   optind;
extern int   optopt;
extern int   optreset;

extern int getopt(int argc, char* const argv[], const char* optstring);

#endif
