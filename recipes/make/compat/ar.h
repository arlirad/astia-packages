/* Minimal <ar.h> for the Astia libc: the archive member header defined by the
 * common Unix ar format.  The libc package does not ship this header yet. */
#ifndef ASTIA_COMPAT_AR_H
#define ASTIA_COMPAT_AR_H

#define ARMAG "!<arch>\n"
#define SARMAG 8
#define ARFMAG "`\n"

struct ar_hdr {
    char ar_name[16];
    char ar_date[12];
    char ar_uid[6];
    char ar_gid[6];
    char ar_mode[8];
    char ar_size[10];
    char ar_fmag[2];
};

#endif
