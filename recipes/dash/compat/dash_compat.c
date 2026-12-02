/* Functions dash expects from a POSIX/glibc libc that the Astia libc does not
 * provide yet.  Kept in the recipe until the libc package grows them. */
#include <signal.h>
#include <stdio.h>
#include <string.h>
#include <sys/resource.h>
#include <sys/wait.h>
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

char* strsignal(int signal) {
    static char buffer[32];

    snprintf(buffer, sizeof buffer, "signal %d", signal);

    return buffer;
}
