# astia-pkg

Package repository for [Astia](https://github.com/arlirad/astia), format schema 2.

```
x86_64/
  index.json                 catalog for this CPU architecture
  hello.1.0.0.tar.gz         <name>.<version>.tar.<compression>
```

The architecture lives in the URL path, not in the package: every entry in an
index is for that architecture by construction.

## Layout rules

- Archive name is deterministic: `<name>.<version>.tar.gz`. No extra suffix,
  no per-architecture suffix (that is the directory).
- Entries are sorted, timestamps and ownership are zeroed, so the same payload
  always produces the same `sha256`.
- Payload members are regular files and directories only. No symlinks, hard
  links, devices, setuid/setgid, absolute paths or `..`.
- Headers live under `lib/include`, the sysroot the compiler searches (same as
  libc, kernel-headers and zlib). `make-package.py` rejects a top-level
  `include/` payload, which would only pollute the image root.
- `package.json` is inside the archive: `format_schema`, `name`, `version`,
  `files[]` (`path`, `type`, `mode`, `size`, `sha256`), `dependencies[]`
  (`{name, constraint}` with a mini-parser: `1.2.3`, `>=1.2.0, <2.0.0`),
  `provides`, `conflicts`, and optional `drives[]` hardware matches.
- Configuration files set `"config": true` and live under `etc/`. They are kept
  on remove and are not overwritten when edited.

## Adding a package

```sh
tools/make-package.py --root hello/root --name hello --version 1.0.1 \
    --out x86_64 --summary "Hello world for Astia" --license MIT
tools/make-index.py --repo . --arch x86_64
```

`make-package.py` prints the index entry (`sha256`, `size`) and
`make-index.py` rewrites `x86_64/index.json` from the archives present.

### Accounts

A package that needs a user or group declares it in the manifest; the client
creates it on install.  With the recipe tooling:

```yaml
users:
  - name: sshd
    group: sshd
    home: /var/empty
    shell: /bin/false
    system: true
```

`repo.py` turns each entry into a `--user name:group:home:shell[:system]`
argument for `make-package.py`.  System accounts get the first free id in
100..999 (ordinary accounts 1000..60000), existing names keep their id, and
removing a package leaves the account in place.

### Groups

`groups.yaml` at the repository root names sets of packages; `make-index.py`
publishes them under `groups` in `index.json`:

```yaml
groups:
  astia:
    - kernel
    - init
    - libc
    - coreutils
```

`pkg install astia` installs every member explicitly, the way pacman groups
do.  Members must be packages published in this repository and a group may not
share its name with one.  `make-index.py` fails instead of publishing a group
that names an unknown package.

## Hardware matches (`drives`)

Driver packages can advertise the hardware they drive in the package index so
an installer can match detected PCI/USB/platform devices to packages.  The
entries use the same schema as a kernel module's `module.yaml` `match` list:

```json
"modrtl8188cu": {
  "versions": {
    "0.1.0": {
      "compression": "gzip",
      "sha256": "...",
      "size": 12345,
      "dependencies": [{"name": "modwifi"}],
      "drives": [
        {
          "bus": "usb",
          "vendor": "0x0bda",
          "device": "0x8176",
          "class": "0xff"
        }
      ]
    }
  }
}
```

`drives` entries are alternatives; fields inside an entry are ANDed, omitted
fields are wildcards, and `modalias` is exclusive with the structured fields.
`tools/make-package.py --drive '<json>'` writes the entries into
`package.json`; `tools/make-index.py` copies them into the version's index
record and rejects an exact match claimed by two packages.

Recipes normally extract the list from the module manifest instead of
duplicating hardware IDs:

```yaml
name: modnvme
# ...
drives_from: module.yaml
```

`tools/repo.py` reads `match` from the path relative to the unpacked source
tree and normalizes the values to lowercase hexadecimal strings before calling
`make-package.py`.  A hardware-free module (such as the `wifi` control plane)
simply has no `match` entries and therefore no `drives` field in the index.

## Kernel module packages

Loadable kernel modules live in external `astiamod-*` repositories and use
package names prefixed with `mod` (`modnvme`, `modwifi`, ...).  Recipes build
the module from a tagged checkout and install both the `.km` file and its
`module.yaml` metadata under `mod/`.  Their `depends` mirror the module's
`module.yaml` `depends` list translated to those package names, plus any bus or
protocol modules the driver needs at runtime; for example `modintel8265`
depends on `modwifi` and the network stack modules.  Driver packages declare
`drives_from: module.yaml` so their hardware matches are extracted from
`module.yaml` instead of duplicated, while control-plane or filesystem modules
without hardware matches omit it.

## Firmware packages

Non-free firmware lives in separate data packages rather than in a driver's
MIT module repository.  Firmware packages use names prefixed with `firmware`
(`firmwareintel8265`, `firmwarertl8188cu`, ...) and install the unmodified
upstream blobs under `mod/firmware/`, with the vendor licence texts under
`mod/firmware/licenses/`.

A firmware recipe pins the linux-firmware release and every file checksum with
`upstream.kind: files`:

```yaml
upstream:
  kind: files
  files:
    - name: iwlwifi-8265-36.ucode
      url: https://gitlab.com/kernel-firmware/linux-firmware/-/raw/20261124/intel/iwlwifi/iwlwifi-8265-36.ucode
      sha256: 1336afcd028ed094d1fe33893c84c273bb5711be52970040344a75a12f276d56
```

`tools/repo.py` downloads each file into `source/` and fails on a checksum
mismatch; the normal `install` entries (with `base: source`) place the files in
the package payload.

Module recipes get the firmware dependency automatically: when a recipe is
named `mod<name>` and a `firmware<name>` recipe exists, `tools/repo.py` adds
`firmware<name>` to the package `depends`, and `tools/dependencies.py` includes
the inferred edge in its validation graph and reverse-dependent checks.  An
explicit `depends` entry for the same firmware package is kept as written and
is not duplicated.

## Pruning old versions

`tools/prune.py` keeps a rolling window of versions per package:

```sh
tools/prune.py --repo . --arch x86_64 --keep 8           # dry run
tools/prune.py --repo . --arch x86_64 --keep 8 --apply   # delete + rebuild index
tools/repo.py --prune --keep 8 --dry-run                  # same via the repo tool
```

Only the newest N archives of each package stay in the working tree; the
index is regenerated from what remains.  `--orphans` also drops archives
that no index entry references.  Run it after publishing (or from cron).

## Dependency checks

After `repo.py --publish` (or `--build`) publishes a package, it automatically
checks every reverse dependent (any recipe naming the package in `depends` or
`build_requires`).  For each published architecture, a temporary root syncs
`file://<repo>` and installs every indexed dependent package with the
configured `pkg_host`; `build_requires` constraints from recipes declaring that
architecture are resolved against the index and installed as well.  Failures
are printed as `repo: dependency check: ... FAILED: ...` lines and make
`repo.py` exit non-zero after the publish completes.
`--no-dependency-check` skips this automatic pass.

Run the check manually:

```sh
tools/repo.py --check-dependents libc --arch x86_64
tools/repo.py --check-dependents libc          # every architecture libc declares
```

Dependents that are not indexed for an architecture, or recipes that do not
declare it, are skipped with `repo: dependency check: skip ...` lines.

`tools/dependencies.py` provides a fast, toolchain-free check of recipe
dependency names, constraint syntax and cycles; the `Recipe dependencies`
workflow runs it and `python3 tools/test_dependencies.py` on pull requests and
pushes to `main`.

## Consuming it

`/etc/pkg.yaml` on the machine:

```yaml
repos:
  - name: astia
    url: https://raw.githubusercontent.com/arlirad/astia-packages/refs/heads/main/
```

Then `pkg -s`, `pkg -i hello`, `pkg list`, `pkg remove hello`.

## Bring-up architectures

A new port starts as a bring-up architecture: `<arch>/index.json` exists and
publishes only the packages that build, with `--allow-missing-groups` so the
`astia` group carries the members available there.  A recipe declares
`<arch>` in its `architectures` list once its package is published.

`riscv64` (lp64d, `riscv64-unknown-elf` clang/lld) and `ppc32` (big-endian
e500v2 soft-float, `powerpc-unknown-elf` clang/lld) are the bring-up ports.
`libc` is seeded from the configured `ASTIA_SYSROOT` until an astialibc
release carries the merged port, and `repo.py --no-verify` skips the native
`pkg` install check while the dependency closure is not published yet.

ppc32 executables are non-PIE for now: the startup object is not position
independent.  They also link `lib/libsoftfp-ppc32.a` (installed by `libc`)
because `libc.so` leaves the IBM double-double long-double helpers to the
program.  `repo.py --verify` accepts a non-PIE executable for ppc32.

## C++ standard library

`libcxx` installs libc++ headers and a static runtime subset under
`lib/include/c++/v1` and `lib/lib/libc++.a`.  The Astia configuration disables
threads, localization (so `<iostream>` is unavailable), filesystem, random
device and the timezone database, and narrows wide-character support to what
astialibc implements.  The objects are built with `-fPIC`, so they link into
both static and PIE executables.

`libcxx 23.1.6` depends on `libc >=0.1.45`: publish that libc release for every
architecture before publishing the libcxx package.

## Trust

Packages are unsigned digests for now: HTTPS protects transport, not
authorship. Signed indexes are planned.
