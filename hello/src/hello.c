#include <stdio.h>

int main(int argc, char** argv) {
    printf("hello from astia-pkg");

    if (argc > 1)
        printf(" (%s)", argv[1]);

    putchar('\n');

    return 0;
}
