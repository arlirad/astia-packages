/* Functions packages expect from a POSIX/glibc libc that the Astia libc does
 * not provide yet.  Kept shared until the libc package grows them. */
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <sys/wait.h>
#include <time.h>
#include <wchar.h>
#include <unistd.h>

#ifndef MB_LEN_MAX
#define MB_LEN_MAX 4
#endif
#include <unistd.h>

char* stpcpy(char* destination, const char* source) {
    while ((*destination = *source++) != '\0')
        ++destination;

    return destination;
}

char* stpncpy(char* destination, const char* source, size_t length) {
    size_t index = 0;

    for (; index < length && source[index] != '\0'; ++index)
        destination[index] = source[index];

    for (; index < length; ++index)
        destination[index] = '\0';

    return destination + index;
}

pid_t vfork(void) {
    return fork();
}

pid_t wait3(int* status, int options, struct rusage* usage) {
    if (usage != NULL)
        memset(usage, 0, sizeof *usage);

    return waitpid(-1, status, options);
}

size_t __fpending(FILE* stream) {
    /* Buffered bytes = logical position minus the position the descriptor has
     * already flushed.  Streams that cannot tell return 0. */
    const off_t position = ftello(stream);

    if (position < 0)
        return 0;

    const off_t flushed = lseek(fileno(stream), 0, SEEK_CUR);

    if (flushed < 0 || position <= flushed)
        return 0;

    return (size_t) (position - flushed);
}

/* Astia has rand()/srand() but not the random() family. */
long random(void) {
    return rand();
}

void srandom(unsigned int seed) {
    srand(seed);
}

/* Astia has no setpriority; callers only use it to lower benchmark priority. */
int setpriority(int which, int who, int priority) {
    (void) which;
    (void) who;
    (void) priority;

    return 0;
}

char* nl_langinfo(int item) {
    /* ASCII is the safe answer: multibyte paths in the callers stay off. */
    (void) item;

    return (char*) "ANSI_X3.4-1968";
}

wint_t putwc(wchar_t wc, FILE* stream) {
    char       buffer[MB_LEN_MAX];
    mbstate_t  state = {0};

    const size_t length = wcrtomb(buffer, wc, &state);

    if (length == (size_t) -1)
        return WEOF;

    if (fwrite(buffer, 1, length, stream) != length)
        return WEOF;

    return (wint_t) wc;
}

int usleep(unsigned int microseconds) {
    const struct timespec requested = {
        .tv_sec = (time_t) (microseconds / 1000000),
        .tv_nsec = (long) (microseconds % 1000000) * 1000,
    };

    return nanosleep(&requested, NULL);
}

char* strsignal(int signal) {
    static char buffer[32];

    snprintf(buffer, sizeof buffer, "signal %d", signal);

    return buffer;
}
