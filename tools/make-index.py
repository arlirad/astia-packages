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


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--repo", required=True)
    parser.add_argument("--arch", required=True)
    parser.add_argument("--name", default="astia")
    parser.add_argument("--channel", default="stable")
    args = parser.parse_args()

    directory = os.path.join(args.repo, args.arch)
    if not os.path.isdir(directory):
        fail(f"missing architecture directory: {directory}")

    packages = {}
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
        packages.setdefault(name, {"versions": {}})["versions"][version] = {
            "compression": "gzip",
            "sha256": hashlib.sha256(payload).hexdigest(),
            "size": len(payload),
            "dependencies": manifest.get("dependencies", []),
        }

    stamp = int(os.environ.get("SOURCE_DATE_EPOCH", str(int(time.time()))))
    index = {
        "schema": 2,
        "arch": args.arch,
        "generated_at": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(stamp)),
        "repository": {"name": args.name, "channel": args.channel},
        "packages": packages,
    }
    output = os.path.join(directory, "index.json")
    with open(output, "w", encoding="utf-8") as handle:
        json.dump(index, handle, sort_keys=True, indent=2)
        handle.write("\n")
    print(f"make-index: {output} ({len(packages)} package(s))")


if __name__ == "__main__":
    main()
