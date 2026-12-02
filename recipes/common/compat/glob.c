/* Minimal glob(): expands *, ? and brackets over the filesystem. */
#include "glob.h"
#include "fnmatch.h"

#include <dirent.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>

struct list {
    char** items;
    size_t count;
    size_t capacity;
};

static int push(struct list* list, const char* item) {
    if (list->count + 1 >= list->capacity) {
        const size_t grown_capacity = list->capacity == 0 ? 16 : list->capacity * 2;

        char** grown = realloc(list->items, grown_capacity * sizeof *grown);

        if (grown == NULL)
            return -1;

        list->items    = grown;
        list->capacity = grown_capacity;
    }

    char* copy = strdup(item);

    if (copy == NULL)
        return -1;

    list->items[list->count++] = copy;

    return 0;
}

static void release(struct list* list) {
    for (size_t index = 0; index < list->count; ++index)
        free(list->items[index]);

    free(list->items);

    list->items    = NULL;
    list->count    = 0;
    list->capacity = 0;
}

static int compare(const void* left, const void* right) {
    return strcmp(*(char* const*) left, *(char* const*) right);
}

static int has_magic(const char* component) {
    return strpbrk(component, "*?[") != NULL;
}

static int exists(const char* path) {
    struct stat info;

    return stat(path[0] == '\0' ? "." : path, &info) == 0;
}

static char* join(const char* prefix, const char* component) {
    const size_t prefix_length = strlen(prefix);
    const size_t component_length = strlen(component);

    const int separator = prefix_length != 0 && prefix[prefix_length - 1] != '/';

    char* result = malloc(prefix_length + (size_t) separator + component_length + 1);

    if (result == NULL)
        return NULL;

    memcpy(result, prefix, prefix_length);

    size_t offset = prefix_length;

    if (separator)
        result[offset++] = '/';

    memcpy(result + offset, component, component_length);

    result[offset + component_length] = '\0';

    return result;
}

static int expand(const char* prefix, const char* pattern, int flags, struct list* out) {
    if (*pattern == '\0') {
        if (exists(prefix) && push(out, prefix[0] == '\0' ? "." : prefix) != 0)
            return -1;

        return 0;
    }

    const char* slash = strchr(pattern, '/');
    const size_t length = slash != NULL ? (size_t) (slash - pattern) : strlen(pattern);

    char* component = malloc(length + 1);

    if (component == NULL)
        return -1;

    memcpy(component, pattern, length);
    component[length] = '\0';

    const char* rest = slash != NULL ? slash + 1 : pattern + length;

    if (!has_magic(component)) {
        char* next = join(prefix, component);

        free(component);

        if (next == NULL)
            return -1;

        const int status = expand(next, rest, flags, out);

        free(next);

        return status;
    }

    const char* directory = prefix[0] == '\0' ? "." : prefix;
    DIR*        handle    = opendir(directory);

    if (handle == NULL) {
        free(component);

        return 0;
    }

    const int period = (flags & GLOB_PERIOD) || component[0] == '.';

    for (struct dirent* entry = readdir(handle); entry != NULL; entry = readdir(handle)) {
        if (entry->d_name[0] == '.' && !period)
            continue;

        if (strcmp(entry->d_name, ".") == 0 || strcmp(entry->d_name, "..") == 0)
            continue;

        if (fnmatch(component, entry->d_name, 0) != 0)
            continue;

        char* next = join(prefix, entry->d_name);

        if (next == NULL) {
            closedir(handle);
            free(component);

            return -1;
        }

        const int status = expand(next, rest, flags, out);

        free(next);

        if (status != 0) {
            closedir(handle);
            free(component);

            return status;
        }
    }

    closedir(handle);
    free(component);

    return 0;
}

int glob(const char* pattern, int flags, int (*errfunc)(const char*, int),
         glob_t* result) {
    (void) errfunc;

    if (result == NULL)
        return GLOB_ABORTED;

    memset(result, 0, sizeof *result);

    struct list list = {0};

    const char* start = pattern;
    char*       prefix = calloc(1, 1);

    if (prefix == NULL)
        return GLOB_NOSPACE;

    if (pattern[0] == '/') {
        free(prefix);
        prefix = strdup("/");

        if (prefix == NULL)
            return GLOB_NOSPACE;

        while (*start == '/')
            ++start;
    }

    const int status = expand(prefix, start, flags, &list);

    free(prefix);

    if (status != 0) {
        release(&list);

        return GLOB_NOSPACE;
    }

    if (list.count == 0) {
        if (flags & GLOB_NOCHECK) {
            if (push(&list, pattern) != 0) {
                release(&list);

                return GLOB_NOSPACE;
            }
        } else {
            release(&list);

            return GLOB_NOMATCH;
        }
    }

    if (!(flags & GLOB_NOSORT) && list.count > 1)
        qsort(list.items, list.count, sizeof *list.items, compare);

    result->gl_pathc = list.count;
    result->gl_pathv = list.items;

    return 0;
}

void globfree(glob_t* result) {
    if (result == NULL)
        return;

    if (result->gl_pathv != NULL) {
        for (size_t index = 0; index < result->gl_pathc; ++index)
            free(result->gl_pathv[index]);

        free(result->gl_pathv);
    }

    result->gl_pathc = 0;
    result->gl_pathv = NULL;
}
