#!/usr/bin/env python3
"""Prune old package versions, keeping the newest N of each package.

The repository keeps a rolling window of versions: the newest `--keep`
(default 8) archives of every package stay, older ones are removed from
the working tree and the index is regenerated.  History still contains
the removed archives; this only bounds what a fresh checkout and the
package server have to carry.

Dry run by default.  Pass --apply to delete, --orphans to also drop
archives that no index entry references.
"""

import argparse
import os
import pathlib
import subprocess
import sys

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))

from repo import load_index_repo, semver_key  # noqa: E402

ARCHIVE_SUFFIXES = (".tar.gz", ".tar.xz", ".tar.zst")


def archive_name(name, version):
    return f"{name}.{version}"


def find_archive(directory, name, version):
    for suffix in ARCHIVE_SUFFIXES:
        path = directory / f"{archive_name(name, version)}{suffix}"
        if path.is_file():
            return path
    return None


def split_archive(filename):
    """Return (name, version) for a package archive filename, or None."""
    for suffix in ARCHIVE_SUFFIXES:
        if filename.endswith(suffix):
            stem = filename[: -len(suffix)]
            break
    else:
        return None

    # Package names never contain a dot; the version does.
    if "." not in stem:
        return None

    name, version = stem.split(".", 1)
    return name, version


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--repo", default=".", help="repository root")
    parser.add_argument("--arch", default="x86_64")
    parser.add_argument("--keep", type=int, default=8,
                        help="newest versions to keep per package (default 8)")
    parser.add_argument("--apply", action="store_true",
                        help="delete files (default: dry run)")
    parser.add_argument("--orphans", action="store_true",
                        help="also delete archives not referenced by the index")
    args = parser.parse_args()

    if args.keep < 1:
        print("prune: --keep must be at least 1", file=sys.stderr)
        return 2

    root = pathlib.Path(args.repo).resolve()
    directory = root / args.arch
    if not directory.is_dir():
        print(f"prune: missing architecture directory: {directory}", file=sys.stderr)
        return 2

    index = load_index_repo(root, args.arch)
    packages = index.get("packages", {})

    removed = []
    kept = {}

    for name, entry in packages.items():
        versions = list(entry.get("versions", {}))
        if not versions:
            continue

        ordered = sorted(versions, key=semver_key)
        keep = ordered[-args.keep:]
        drop = ordered[:-args.keep]

        kept[name] = keep
        for version in drop:
            archive = find_archive(directory, name, version)
            removed.append((name, version, archive))

    orphaned = []
    if args.orphans:
        referenced = {
            archive_name(name, version)
            for name, versions in kept.items()
            for version in versions
        }
        doomed = {archive for _, _, archive in removed if archive is not None}
        for entry in sorted(os.listdir(directory)):
            parsed = split_archive(entry)
            if parsed is None:
                continue
            name, version = parsed
            path = directory / entry
            if archive_name(name, version) not in referenced and path not in doomed:
                orphaned.append(path)

    for name, version, archive in removed:
        state = "delete" if args.apply else "would delete"
        path = archive.name if archive is not None else "(archive missing)"
        print(f"prune: {state} {name} {version} ({path})")

    for path in orphaned:
        state = "delete" if args.apply else "would delete"
        print(f"prune: {state} orphan {path.name}")

    if not removed and not orphaned:
        print("prune: nothing to do")
        return 0

    if not args.apply:
        print(f"prune: dry run; {len(removed)} version(s), "
              f"{len(orphaned)} orphan(s) would be removed (use --apply)")
        return 0

    def unlink(path):
        try:
            path.unlink()
        except FileNotFoundError:
            pass

    for _, _, archive in removed:
        if archive is not None:
            unlink(archive)

    for path in orphaned:
        unlink(path)

    # The index is derived state: rebuild it from what is left on disk.
    subprocess.run(
        [sys.executable, str(root / "tools" / "make-index.py"),
         "--repo", str(root), "--arch", args.arch, "--name",
         index.get("repository", {}).get("name", "astia")],
        check=True,
    )

    print(f"prune: removed {len(removed)} version(s), {len(orphaned)} orphan(s)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
