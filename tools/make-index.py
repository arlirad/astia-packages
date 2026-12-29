#!/usr/bin/env python3
"""Regenerate <repo>/<arch>/index.json from the archives in that directory."""

import argparse
import gzip
import hashlib
import json
import os
import sys
import tarfile
import time

from drives import DriveError, normalize_drives

try:
    import yaml
except ImportError:  # pragma: no cover - the bot environment ships PyYAML
    yaml = None


def fail(message):
    print(f"make-index: {message}", file=sys.stderr)
    sys.exit(1)


def read_manifest(path):
    with tarfile.open(path, "r:gz") as tar:
        try:
            member = tar.getmember("package.json")
        except KeyError:
            fail(f"{path}: missing package.json")
        return json.loads(tar.extractfile(member).read())


def read_groups(repo, package_names, allow_missing=False):
    """Load groups.yaml, failing when a member is not in this repository.

    A bring-up architecture may only have a subset of the packages published;
    with allow_missing those members are skipped so the partial index still
    carries every group that can be satisfied by this architecture."""
    path = os.path.join(repo, "groups.yaml")
    if not os.path.isfile(path):
        return {}

    if yaml is None:
        fail("groups.yaml requires PyYAML")

    with open(path, encoding="utf-8") as handle:
        document = yaml.safe_load(handle) or {}

    groups = {}
    for name, members in (document.get("groups") or {}).items():
        name = str(name)
        if name in package_names:
            fail(f"group {name} has the same name as a package")
        if len(name) >= 32:
            fail(f"group name {name} is too long")
        if not members:
            fail(f"group {name} has no members")
        seen = []
        for member in members:
            member = str(member)
            if member not in package_names:
                if allow_missing:
                    continue
                fail(f"group {name} names unknown package {member}")
            if member not in seen:
                seen.append(member)
        if seen:
            groups[name] = sorted(seen)
    return groups


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--repo", required=True)
    parser.add_argument("--arch", required=True)
    parser.add_argument("--name", default="astia")
    parser.add_argument("--channel", default="stable")
    parser.add_argument("--allow-missing-groups", action="store_true",
                        help="skip group members not published for this arch")
    args = parser.parse_args()

    directory = os.path.join(args.repo, args.arch)
    if not os.path.isdir(directory):
        fail(f"missing architecture directory: {directory}")

    packages = {}
    drive_owners = {}
    for entry in sorted(os.listdir(directory)):
        if not entry.endswith(".tar.gz"):
            continue
        path = os.path.join(directory, entry)
        manifest = read_manifest(path)
        with open(path, "rb") as handle:
            payload = handle.read()
        name = manifest["name"]
        version = manifest["version"]
        expected = f"{name}.{version}.tar.gz"
        if entry != expected:
            fail(f"{entry}: expected deterministic name {expected}")
        try:
            drives = normalize_drives(manifest.get("drives", []), f"{entry}: drives")
        except DriveError as error:
            fail(str(error))
        for drive in drives:
            key = json.dumps(drive, sort_keys=True, separators=(",", ":"))
            previous = drive_owners.get(key)
            if previous is not None and previous != name:
                fail(f"{entry}: drive match {key} is already claimed by {previous}")
            drive_owners[key] = name
        record = {
            "compression": "gzip",
            "sha256": hashlib.sha256(payload).hexdigest(),
            "size": len(payload),
            "dependencies": manifest.get("dependencies", []),
        }
        if drives:
            record["drives"] = drives
        packages.setdefault(name, {"versions": {}})["versions"][version] = record

    stamp = int(os.environ.get("SOURCE_DATE_EPOCH", str(int(time.time()))))
    groups = read_groups(args.repo, set(packages), args.allow_missing_groups)

    index = {
        "schema": 2,
        "arch": args.arch,
        "generated_at": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(stamp)),
        "repository": {"name": args.name, "channel": args.channel},
        "packages": packages,
    }
    if groups:
        index["groups"] = groups
    output = os.path.join(directory, "index.json")
    with open(output, "w", encoding="utf-8") as handle:
        json.dump(index, handle, sort_keys=True, separators=(",", ":"))
        handle.write("\n")
    print(f"make-index: {output} ({len(packages)} package(s))")


if __name__ == "__main__":
    main()
