/* __fpending for builds that use gnulib's replacements without the shared
 * shims: buffered bytes = logical position minus the flushed descriptor. */
#include <stdio.h>
#include <sys/types.h>
#include <unistd.h>

size_t __fpending(FILE* stream) {
    const off_t position = ftello(stream);

    if (position < 0)
        return 0;

    const off_t flushed = lseek(fileno(stream), 0, SEEK_CUR);

    if (flushed < 0 || position <= flushed)
        return 0;

    return (size_t) (position - flushed);
}
