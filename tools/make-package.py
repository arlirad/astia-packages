#!/usr/bin/env python3
"""Build a deterministic schema-2 Astia package archive.

Layout on disk: --root points at the tree that becomes the package payload.
The archive is always <name>.<version>.tar.<ext>, with sorted entries, zeroed
timestamps and ownership, so identical input gives identical bytes (and thus an
identical sha256 in the repository index).
"""

import argparse
import fnmatch
import gzip
import hashlib
import json
import os
import re
import stat
import sys
import tarfile

from drives import DriveError, normalize_drives, parse_drive_json

COMPRESSION_EXT = {"gzip": "gz", "zstd": "zst", "xz": "xz"}


def fail(message):
    print(f"make-package: {message}", file=sys.stderr)
    sys.exit(1)


def dependency(text):
    match = re.match(r"^([A-Za-z0-9][A-Za-z0-9+_.-]*)\s*(.*)$", text)

    if match is None:
        fail(f"invalid dependency: {text}")

    name, constraint = match.groups()
    entry = {"name": name}

    if constraint:
        entry["constraint"] = constraint

    return entry


def normalize(name):
    if name.startswith("/") or "\\" in name:
        fail(f"invalid path in payload: {name}")
    parts = [part for part in name.split("/") if part not in ("", ".")]
    if any(part == ".." for part in parts) or not parts:
        fail(f"invalid path in payload: {name}")
    # Headers belong to the sysroot include directory, exactly like libc,
    # kernel-headers and zlib.  A top-level "include" pollutes "/" and is
    # never searched by the compiler, so catch it before publishing.
    if parts[0] == "include":
        fail(f"header path '{'/'.join(parts)}' must live under lib/include")
    return "/".join(parts)


def walk(root):
    entries = []
    for directory, subdirs, files in os.walk(root):
        subdirs.sort()
        files.sort()
        for name in subdirs + files:
            full = os.path.join(directory, name)
            relative = normalize(os.path.relpath(full, root))
            info = os.lstat(full)
            if stat.S_ISDIR(info.st_mode):
                entries.append((relative, "dir", info, None))
            elif stat.S_ISREG(info.st_mode):
                with open(full, "rb") as handle:
                    data = handle.read()
                entries.append((relative, "file", info, data))
            else:
                fail(f"unsupported payload member: {relative} (symlinks/devices are not allowed)")
    entries.sort(key=lambda entry: entry[0])
    return entries


def user_account(spec):
    parts = spec.split(":")
    if len(parts) < 4:
        raise SystemExit(
            "make-package: --user expects name:group:home:shell[:system]")
    name, group, home, shell = parts[:4]
    entry = {"name": name, "group": group, "home": home, "shell": shell}
    flags = parts[4:]
    if len(flags) > 1:
        raise SystemExit("make-package: --user has too many fields")
    entry["system"] = bool(flags and flags[0] not in ("", "0", "false", "no"))
    return entry


def build(args):
    entries = walk(args.root)

    try:
        drives = normalize_drives(
            [parse_drive_json(item) for item in args.drive], "drives")
    except DriveError as error:
        fail(str(error))

    patterns = [pattern.strip("/") for pattern in args.config]

    for pattern in patterns:
        if not pattern.startswith("etc/"):
            fail(f"config files must live under etc/: {pattern}")

    def is_config(path):
        return any(fnmatch.fnmatch(path, pattern) for pattern in patterns)

    files = []
    for path, kind, info, data in entries:
        mode = info.st_mode & 0o777
        if mode & 0o6000:
            fail(f"setuid/setgid is not allowed: {path}")
        if kind == "file":
            files.append({
                "path": path, "type": "file", "mode": mode, "config": is_config(path),
                "size": len(data), "sha256": hashlib.sha256(data).hexdigest(),
            })
        else:
            files.append({
                "path": path, "type": "dir", "mode": mode,
                "size": 0, "sha256": hashlib.sha256(b"").hexdigest(),
            })

    manifest = {
        "format_schema": 2,
        "name": args.name,
        "version": args.version,
        "files": files,
        "dependencies": [dependency(item) for item in args.dependency],
        "provides": args.provides,
        "conflicts": args.conflicts,
        "installed_size": sum(entry["size"] for entry in files),
    }
    if args.summary:
        manifest["summary"] = args.summary
    if args.license:
        manifest["license"] = args.license
    if drives:
        manifest["drives"] = drives
    if args.user:
        manifest["users"] = sorted(
            (user_account(spec) for spec in args.user),
            key=lambda entry: entry["name"])

    document = json.dumps(manifest, sort_keys=True, separators=(",", ":")).encode() + b"\n"

    extension = COMPRESSION_EXT[args.compression]
    archive = os.path.join(args.out, f"{args.name}.{args.version}.tar.{extension}")

    with open(archive, "wb") as raw:
        with gzip.GzipFile(fileobj=raw, mode="wb", mtime=0, filename="") as compressed:
            with tarfile.open(fileobj=compressed, mode="w",
                              format=tarfile.USTAR_FORMAT) as tar:
                info = tarfile.TarInfo("package.json")
                info.size = len(document)
                info.mode = 0o644
                info.mtime = 0
                info.uid = info.gid = 0
                info.uname = info.gname = ""
                tar.addfile(info, io_bytes(document))

                for path, kind, info, data in entries:
                    member = tarfile.TarInfo(path)
                    member.mode = info.st_mode & 0o777
                    member.mtime = 0
                    member.uid = member.gid = 0
                    member.uname = member.gname = ""
                    if kind == "dir":
                        member.type = tarfile.DIRTYPE
                        member.size = 0
                        tar.addfile(member)
                    else:
                        member.size = len(data)
                        tar.addfile(member, io_bytes(data))

    with open(archive, "rb") as handle:
        payload = handle.read()

    print(json.dumps({
        "archive": os.path.basename(archive),
        "compression": args.compression,
        "sha256": hashlib.sha256(payload).hexdigest(),
        "size": len(payload),
        "dependencies": [dependency(item) for item in args.dependency],
        "drives": drives,
    }, sort_keys=True, indent=2))


def io_bytes(data):
    import io
    return io.BytesIO(data)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--root", required=True)
    parser.add_argument("--name", required=True)
    parser.add_argument("--version", required=True)
    parser.add_argument("--out", required=True)
    parser.add_argument("--compression", default="gzip", choices=sorted(COMPRESSION_EXT))
    parser.add_argument("--summary")
    parser.add_argument("--license")
    parser.add_argument("--dep", dest="dependency", action="append", default=[])
    parser.add_argument("--drive", action="append", default=[],
                        help="hardware match as a JSON object (repeatable)")
    parser.add_argument("--config", dest="config", action="append", default=[])
    parser.add_argument("--provides", action="append", default=[])
    parser.add_argument("--conflicts", action="append", default=[])
    parser.add_argument("--user", action="append", default=[],
                        help="account as name:group:home:shell[:system]")
    build(parser.parse_args())


if __name__ == "__main__":
    main()
