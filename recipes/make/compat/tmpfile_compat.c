/* Astia's libc does not provide tmpfile(); GNU Make uses it for anonymous
 * temporary files when the kernel has no O_TMPFILE support.  Implement the
 * POSIX contract on top of mkstemp() and unlink(). */
#include <stdio.h>
#include <unistd.h>

FILE* tmpfile(void) {
    char path[] = "/tmp/make-tmpfile-XXXXXX";

    int fd = mkstemp(path);

    if (fd < 0)
        return NULL;

    unlink(path);

    FILE* file = fdopen(fd, "w+b");

    if (file == NULL) {
        close(fd);

        return NULL;
    }

    return file;
}
