#!/bin/sh
# Cross-build flex for Astia.  The release tarball ships pre-generated
# scanners, so the build does not need a working flex on the host.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}"

root=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
build=${WORK:?}/build
source=$SOURCE
sysroot=$PREFIX
crt0=${ASTIA_CRT0:-$sysroot/lib/crt0.o}
clang=${CLANG:-clang}
target=${ASTIA_TARGET:-x86_64-unknown-elf}
jobs=${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)}

source=$(CDPATH= cd -- "$source" && pwd)
resource_dir=$("$clang" --target="$target" -print-resource-dir)
builtins=$(find "$resource_dir" -name "libclang_rt.builtins-x86_64.a" -print -quit)

mkdir -p "$build"
cat >"$build/astia-cc" <<WRAP
#!/bin/sh
case " \$* " in
  *" -c "*|*" -E "*|*" -S "*) runtime="" ;;
  *" -shared "*) runtime="-nostdlib -Wl,-shared -Wl,--sysroot=$sysroot" ;;
  *) runtime="-nostdlib -Wl,-Bdynamic -Wl,-pie -Wl,-e,_start -Wl,--dynamic-linker=/lib/ld.astia.so -Wl,-rpath-link,$sysroot/lib -Wl,--sysroot=$sysroot $crt0 $builtins $sysroot/lib/libc.so" ;;
esac
exec $clang --target=$target -Wno-unused-command-line-argument -D_POSIX_C_SOURCE=200809L -D_GNU_SOURCE -ffreestanding -fno-builtin -fPIE -fno-stack-protector -fno-asynchronous-unwind-tables -mno-red-zone -nostdinc -isystem "$resource_dir/include" -isystem "$sysroot/lib/include" \$runtime -L"$sysroot/lib" "\$@"
WRAP
chmod +x "$build/astia-cc"


# Astia's libc has no POSIX regex.  flex uses one expression only: the
# skeleton's "^#line ([0-9]+) \"(.*)\"" directive.  Match that directly and
# drop the <regex.h> requirement instead of shipping a regex engine.
python3 - "$source" <<'PATCH'
import sys
import pathlib

source = pathlib.Path(sys.argv[1])

header = source / "src/flexdef.h"
text = header.read_text()
old = """/* Required: regcomp(), regexec() and regerror() in <regex.h> */
#include <regex.h>
"""
new = """/* Astia's libc has no <regex.h>.  flex only needs the skeleton's
 * ^#line ([0-9]+) \"(.*)\" directive, matched by flex_match_linedir(). */
typedef struct { int rm_so; int rm_eo; } regmatch_t;
typedef struct { int unused; } regex_t;
#define REG_EXTENDED 0
"""
assert old in text
text = text.replace(old, new)
text = text.replace("void flex_regcomp(regex_t *preg, const char *regex, int cflags);\n",
                    "bool flex_match_linedir(const char *buf, regmatch_t m[3]);\n")
header.write_text(text)

regex = source / "src/regex.c"
text = regex.read_text()
start = text.index("/** Initialize the regular expressions.")
end = text.index("/** Extract a copy of the match, or NULL if no match.")
new = """/** Initialize the regular expressions.
 * @return true upon success.
 */
bool flex_init_regex(const char *traceline_re)
{
	regex_linedir_compiled = traceline_re != NULL;
	return true;
}

/** Match the skeleton's #line directive without a regex engine.
 * Field 1 is the line number, field 2 the filename.
 */
bool flex_match_linedir(const char *buf, regmatch_t m[3])
{
	const char *digits, *name, *end, *quote;

	if (strncmp(buf, "#line ", 6) != 0)
		return false;

	digits = buf + 6;
	name = digits;
	while (*name >= '0' && *name <= '9')
		name++;
	if (name == digits || *name != ' ')
		return false;

	m[1].rm_so = (int) (digits - buf);
	m[1].rm_eo = (int) (name - buf);
	name++;

	if (*name != '"')
		return false;
	name++;

	end = strchr(name, '\\n');
	if (end == NULL)
		end = name + strlen(name);
	quote = end;
	while (quote > name && quote[-1] != '"')
		quote--;
	if (quote == name || quote[-1] != '"')
		return false;

	m[2].rm_so = (int) (name - buf);
	m[2].rm_eo = (int) (quote - 1 - buf);
	m[0].rm_so = 0;
	m[0].rm_eo = (int) (quote - buf);

	return true;
}

"""
text = text[:start] + new + text[end:]
regex.write_text(text)

filter = source / "src/filter.c"
text = filter.read_text()
old = """		if (ctrl.traceline_re != NULL &&
		    ctrl.traceline_template != NULL &&
		    regexec (&regex_linedir, buf, 3, m, 0) == 0) {"""
new = """		if (ctrl.traceline_re != NULL &&
		    ctrl.traceline_template != NULL &&
		    flex_match_linedir (buf, m)) {"""
assert old in text
filter.write_text(text.replace(old, new))

for name, old, new in (
        ("configure", "for ac_header in regex.h strings.h sys/wait.h unistd.h",
         "for ac_header in strings.h sys/wait.h unistd.h"),
        ("configure.ac", "AC_CHECK_HEADERS([regex.h strings.h sys/wait.h unistd.h], [],",
         "AC_CHECK_HEADERS([strings.h sys/wait.h unistd.h], [],")):
    document = source / name
    text = document.read_text()
    assert old in text
    document.write_text(text.replace(old, new))

for name in ("configure", "configure.ac"):
    document = source / name
    text = document.read_text()
    text = text.replace(
        "dup2 memset regcomp strcasecmp strchr strdup strtol",
        "dup2 memset strcasecmp strchr strdup strtol")
    document.write_text(text)
PATCH

# Editing configure.ac would make the shipped autotools output look stale.
touch "$source/aclocal.m4" "$source/configure"
find "$source" -name 'Makefile.in' -exec touch {} +

cd "$source"
CC="$build/astia-cc" M4=/bin/m4 ./configure \
    --host="$target" --build=x86_64-pc-linux-gnu --prefix=/ \
    --disable-shared --disable-nls \
    >"$build/configure.log" 2>&1

make -j "$jobs" >"$build/make.log" 2>&1
make install DESTDIR="$build/out" >>"$build/install.log" 2>&1

if [ ! -x "$build/out/bin/flex" ]; then
    echo "flex: expected binary missing" >&2
    exit 1
fi
