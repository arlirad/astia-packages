#pragma once

#include <sys/types.h>

#include <stddef.h>

/* The native account database is the traditional, line-oriented format.
 * Password fields are exposed for compatibility but are never interpreted. */
struct passwd {
    char* pw_name;
    char* pw_passwd;
    uid_t pw_uid;
    gid_t pw_gid;
    char* pw_gecos;
    char* pw_dir;
    char* pw_shell;
};

struct passwd* getpwnam(const char* name);
struct passwd* getpwuid(uid_t uid);
void           setpwent(void);
struct passwd* getpwent(void);
void           endpwent(void);

/*
 * The reentrant forms store the entry in *pwd and the strings it points to
 * in the caller's buffer. They use no shared mutable state and may be called
 * concurrently. On success *result is set to pwd; when no entry matches it is
 * set to NULL. ERANGE means the buffer is too small.
 */
int getpwnam_r(const char* name, struct passwd* pwd, char* buffer, size_t buflen,
               struct passwd** result);
int getpwuid_r(uid_t uid, struct passwd* pwd, char* buffer, size_t buflen,
               struct passwd** result);
