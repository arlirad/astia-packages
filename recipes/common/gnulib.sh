# Helpers for packages that bundle gnulib.  Source with: . "$root/../common/gnulib.sh"

# gnulib's fseterr() sets the FILE error indicator by writing to the platform's
# FILE structure; Astia's FILE is opaque.  Enable gnulib's own portable fallback
# (provoke a failed write) and give it the headers that used to be unused.
astia_patch_fseterr() {
    python3 - "$1/lib/fseterr.c" <<'PATCH'
import pathlib
import re
import sys

path = pathlib.Path(sys.argv[1])

if not path.exists():
    raise SystemExit(0)

text = path.read_text()
patched = re.sub(r"^#elif 0\s+/\* unknown\s+\*/", "#elif 1", text, count=1, flags=re.M)
if patched != text:
    patched = patched.replace(
        "#include <errno.h>",
        "#include <errno.h>\n#include <stdlib.h>\n#include <unistd.h>",
        1,
    )
    path.write_text(patched)
PATCH
}
