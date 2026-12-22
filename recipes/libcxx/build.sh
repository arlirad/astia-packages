#!/bin/sh
# Install the libc++ headers into the sysroot include tree with the Astia
# configuration site.  The compiled libraries (libc++, libc++abi, libunwind)
# join this package once the runtime subset is enabled.
set -eu

: "${SOURCE:?}" "${STAGING:?}" "${VERSION:?}"

recipe_dir=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd -P)
headers=$SOURCE/libcxx/include
destination=$STAGING/lib/include/c++/v1

test -d "$headers"

mkdir -p "$destination"
cp -R "$headers/." "$destination/"

# Upstream ships __config_site.in, never a configured site.  Astia's
# configuration (no threads, filesystem, localization or timezone database)
# replaces whatever the source tree carries.
rm -f "$destination/__config_site"
cp "$recipe_dir/__config_site" "$destination/__config_site"
