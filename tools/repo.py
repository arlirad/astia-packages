#!/usr/bin/env python3
"""Astia package repository bot.

Reads `upstreams.yaml`, resolves the newest upstream release for each recipe,
cross-builds it against an Astia checkout, verifies the result with the native
`pkg`, and publishes new packages with one commit per package listing the
architectures that built and verified.

Run it locally: this is deliberately not a CI job.  ``--dry-run`` stops before
committing.
"""

import argparse
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
import hashlib
import json
import os
import pathlib
import re
import shlex
import shutil
import subprocess
import sys
import tempfile
from urllib.parse import urljoin
import time

import yaml

from drives import DriveError, normalize_drives

from dependencies import (
    RecipeGraph,
    load_recipes,
    parse_version,
    recipe_arches,
    recipe_depends,
    satisfies,
)

ROOT = pathlib.Path(__file__).resolve().parents[1]
DEPENDENCY_CHECK_WORKERS = 4


class RepoError(Exception):
    pass


def die(message):
    raise RepoError(message)


def run(command, **kwargs):
    result = subprocess.run(command, **kwargs)

    if result.returncode != 0:
        die(f"command failed ({result.returncode}): {' '.join(map(str, command))}")

    return result


def expand(value, environment):
    """Expand ${NAME:-default} against the environment."""

    def replace(match):
        name, default = match.group(1), match.group(2)
        return environment.get(name, default or "")

    if isinstance(value, str):
        return re.sub(r"\$\{([A-Za-z_][A-Za-z0-9_]*)(?::-([^}]*))?\}", replace, value)

    if isinstance(value, dict):
        return {key: expand(item, environment) for key, item in value.items()}

    if isinstance(value, list):
        return [expand(item, environment) for item in value]

    return value


def component_key(part):
    """Numeric value of one version component, including a letter suffix.

    tmux spells its maintenance releases 3.7a, 3.7b, ... so a component may
    be "7c": the digits are the number and the letters are the patch level.
    """
    match = re.fullmatch(r"(\d+)[pP](\d+)", part)
    if match is not None:
        return int(match.group(1)), int(match.group(2))

    match = re.fullmatch(r"(\d+)([A-Za-z]+)", part)
    if match is not None:
        return int(match.group(1)), sum(
            ord(letter.lower()) - ord("a") + 1 for letter in match.group(2)
        )

    return int(part), 0


def semver_key(version):
    core = version.split("-", 1)[0].split(".")
    numbers = tuple(component_key(part)[0] for part in core)
    letter = sum(component_key(part)[1] for part in core)

    result = numbers + (0,) * (3 - len(numbers))

    return result + (letter,) if letter else result


def package_version(upstream):
    # OpenSSH portable spells its patch level as a p-suffix (9.9p2); the
    # package manager only accepts numeric components, so promote it to one.
    parts = upstream.replace("p", ".").split(".")

    # A letter suffix (tmux 3.7c) becomes the next numeric component.
    expanded = []
    for part in parts:
        match = re.fullmatch(r"(\d+)([A-Za-z]+)", part)
        if match is not None:
            expanded.append(match.group(1))
            expanded.append(
                str(sum(ord(letter.lower()) - ord("a") + 1
                        for letter in match.group(2))))
        else:
            expanded.append(part)
    parts = expanded

    while len(parts) < 3:
        parts.append("0")

    # Some projects zero-pad a component (bc 1.08.2) and SemVer forbids the
    # leading zero, so drop it.
    return ".".join(
        str(int(part)) if part.isdigit() else part for part in parts
    )


def load_config():
    building = pathlib.Path(os.environ.get("BUILDING", ROOT / "building.yaml"))

    if not building.is_file():
        die("building.yaml is missing: copy building.example.yaml and edit it")

    config = expand(yaml.safe_load(building.read_text()), os.environ)

    upstreams = ROOT / "upstreams.yaml"

    if not upstreams.is_file():
        die("upstreams.yaml is missing")

    shared = expand(yaml.safe_load(upstreams.read_text()), os.environ)

    config["arch"] = shared.get("arch", "x86_64")
    config["recipes"] = shared.get("recipes", [])

    config["toolchains"] = validate_toolchains(config.get("toolchains", {}))

    # Recipes reference this as ${ASTIA_ROOT}; keep one source of truth.
    os.environ.setdefault("ASTIA_ROOT", config["astia"]["root"])

    return config


def validate_toolchains(value):
    """Validate the per-architecture toolchains mapping from building.yaml."""
    toolchains = expand(value or {}, os.environ)

    if not isinstance(toolchains, dict):
        die("building.yaml: toolchains must be a mapping of architecture to toolchain")

    for arch, entry in toolchains.items():
        if not isinstance(arch, str) or not arch:
            die("building.yaml: toolchains keys must be architecture names")

        if not isinstance(entry, dict):
            die(f"building.yaml: toolchain for {arch} must be a mapping")

        unknown = sorted(set(entry) - {"cc", "gcc", "bin", "sysroot", "crt0"})
        if unknown:
            die(f"building.yaml: toolchain for {arch} has unknown key(s): {', '.join(unknown)}")

        for key in ("cc", "gcc", "sysroot", "crt0"):
            item = entry.get(key)
            if item is not None and (not isinstance(item, str) or not item):
                die(f"building.yaml: toolchain for {arch}: {key} must be a non-empty string")

        extra = entry.get("bin")
        if extra is not None:
            if isinstance(extra, str):
                pass
            elif isinstance(extra, list):
                if not extra or not all(isinstance(item, str) and item for item in extra):
                    die(f"building.yaml: toolchain for {arch}: bin must be a path or list of paths")
            else:
                die(f"building.yaml: toolchain for {arch}: bin must be a path or list of paths")

    return toolchains


def resolve_toolchain(arch, config):
    """Resolve and validate the toolchain configured for one architecture."""
    entry = (config.get("toolchains") or {}).get(arch) or {}
    prefixes = []

    extra = entry.get("bin")
    for directory in [extra] if isinstance(extra, str) else (extra or []):
        path = pathlib.Path(directory)
        if not path.is_dir():
            die(f"toolchain {arch}: bin directory does not exist: {directory}")
        if str(path) not in prefixes:
            prefixes.append(str(path))

    effective_path = os.pathsep.join(prefixes + [os.environ.get("PATH", "")])
    gcc = entry.get("gcc")

    if gcc:
        if "/" in gcc:
            path = pathlib.Path(gcc)
            if not path.is_file():
                die(f"toolchain {arch}: gcc not found: {gcc}")
            if not os.access(path, os.X_OK):
                die(f"toolchain {arch}: gcc is not executable: {gcc}")
            parent = str(path.parent)
            if parent not in prefixes:
                prefixes.append(parent)
            effective_path = os.pathsep.join(prefixes + [os.environ.get("PATH", "")])
        elif shutil.which(gcc, path=effective_path) is None:
            die(f"toolchain {arch}: gcc not found in PATH: {gcc}")

    cc = entry.get("cc") or os.environ.get("CLANG") or "clang"

    if entry.get("cc"):
        if "/" in cc:
            path = pathlib.Path(cc)
            if not path.is_file():
                die(f"toolchain {arch}: cc not found: {cc}")
            if not os.access(path, os.X_OK):
                die(f"toolchain {arch}: cc is not executable: {cc}")
        elif shutil.which(cc, path=effective_path) is None:
            die(f"toolchain {arch}: cc not found in PATH: {cc}")

    sysroot = entry.get("sysroot")
    if sysroot is not None and not pathlib.Path(sysroot).is_dir():
        die(f"toolchain {arch}: sysroot directory does not exist: {sysroot}")

    crt0 = entry.get("crt0")
    if crt0 is not None and not pathlib.Path(crt0).is_file():
        die(f"toolchain {arch}: crt0 object does not exist: {crt0}")

    return {"cc": cc, "gcc": gcc, "path": prefixes, "sysroot": sysroot,
            "crt0": crt0}


def load_recipe(name):
    path = ROOT / "recipes" / name / "package.yaml"

    if not path.is_file():
        die(f"unknown recipe: {name}")

    recipe = expand(yaml.safe_load(path.read_text()), os.environ)
    recipe["directory"] = path.parent
    recipe.setdefault("architectures", ["x86_64"])

    return recipe


def recipe_drives(recipe, source):
    """Extract normalized `drives` matches from a module manifest."""
    relative = recipe.get("drives_from")
    if relative is None:
        return []

    if not isinstance(relative, str) or not relative:
        die(f"{recipe['name']}: drives_from must be a relative path")

    manifest_path = source / relative
    if not manifest_path.is_file():
        die(f"{recipe['name']}: drives_from manifest not found: {relative}")

    try:
        manifest = yaml.safe_load(manifest_path.read_text())
    except yaml.YAMLError as error:
        die(f"{recipe['name']}: cannot parse {relative}: {error}")

    if not isinstance(manifest, dict):
        die(f"{recipe['name']}: {relative} is not a mapping")

    try:
        return normalize_drives(manifest.get("match", []), f"{relative}: match")
    except DriveError as error:
        die(f"{recipe['name']}: {error}")


def index_path(repo, arch):
    return repo / arch / "index.json"


def load_index_repo(repo, arch):
    path = index_path(repo, arch)

    if not path.is_file():
        return {"schema": 2, "arch": arch, "repository": {"name": "astia", "channel": "stable"},
                "packages": {}}

    return json.loads(path.read_text())


def upstream_tags(recipe):
    url = recipe["upstream"]["git"]
    result = subprocess.run(["git", "ls-remote", "--tags", "--refs", url],
                            text=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE)

    if result.returncode != 0:
        die(f"cannot list tags of {url}: {result.stderr.strip()}")

    pattern = re.compile(recipe["upstream"]["tag"])
    versions = []

    for line in result.stdout.splitlines():
        reference = line.split("refs/tags/", 1)[-1]
        match = pattern.match(reference)

        if match:
            versions.append(match.group("version"))

    if not versions:
        die(f"{recipe['name']}: no tag matches {recipe['upstream']['tag']}")

    return sorted(versions, key=semver_key)


PRERELEASE = re.compile(r"(?:^|[-._])(?:alpha|beta|rc|pre|preview|dev|snapshot|milestone)s?\d*", re.I)

DISCOVERED = {}


def normalise_version(text, prefix=""):
    text = text.strip()
    if prefix and text.startswith(prefix):
        text = text[len(prefix):]
    text = text.lstrip("v")
    return text.replace("_", ".")


def github_releases(recipe, config):
    """Newest non-prerelease GitHub release and its source archive."""
    upstream = recipe["upstream"]
    api = f"https://api.github.com/repos/{upstream['repo']}/releases?per_page=100"
    command = ["curl", "-fsSL"]
    token = os.environ.get("GITHUB_TOKEN") or (
        config.get("github", {}).get("token") if config else None)

    if token:
        command += ["-H", f"Authorization: Bearer {token}"]

    command.append(api)
    releases = json.loads(run(command, text=True, stdout=subprocess.PIPE).stdout)

    candidates = []

    for release in releases:
        if release.get("draft") or release.get("prerelease"):
            continue

        version = normalise_version(release["tag_name"], upstream.get("prefix", ""))
        if PRERELEASE.search(version) or not re.match(r"^\d+\.\d+", version):
            continue

        asset = next((a["browser_download_url"] for a in release.get("assets", [])
                      if a["name"].endswith((".tar.gz", ".tar.xz", ".tar.bz2"))),
                     release.get("tarball_url"))
        candidates.append((version, asset))

    if not candidates:
        die(f"{recipe['name']}: no stable GitHub release found")

    return max(candidates, key=lambda item: semver_key(item[0]))


def listed_version(recipe):
    """Newest stable archive in an upstream directory listing."""
    upstream = recipe["upstream"]
    page = run(["curl", "-fsSL", upstream["url"]], text=True, stdout=subprocess.PIPE).stdout
    pattern = re.compile(upstream["pattern"])
    candidates = []

    for match in pattern.finditer(page):
        version = match.group("version")

        if PRERELEASE.search(version):
            continue

        target = match.group(0).strip()
        for prefix in ('href="', "href='", "href="):
            if target.startswith(prefix):
                target = target[len(prefix):]
                break
        candidates.append((version, urljoin(upstream["url"], target.rstrip('"\''))))

    if not candidates:
        die(f"{recipe['name']}: no stable version listed at {upstream['url']}")

    return max(candidates, key=lambda item: semver_key(item[0]))


def discover(recipe, config):
    """(version, asset) for the upstream, or None for pinned/tagged recipes."""
    upstream = recipe.get("upstream", {})
    kind = upstream.get("kind")

    if kind == "github-releases":
        return github_releases(recipe, config)
    if kind == "listing":
        return listed_version(recipe)

    return None


def newest(recipe, index, config=None):
    """Latest upstream version and whether the index already has it."""
    discovered = discover(recipe, config)

    if discovered is not None:
        version, asset = discovered
        DISCOVERED[recipe["name"]] = asset

        package = package_version(version)
        installed = index.get("packages", {}).get(recipe["name"], {}).get("versions", {})

        return version, package, package in installed

    if recipe.get("version"):
        version = recipe["version"]
        package = package_version(version)
        installed = index.get("packages", {}).get(recipe["name"], {}).get("versions", {})

        return version, package, package in installed

    version = upstream_tags(recipe)[-1]
    package = package_version(version)

    installed = index.get("packages", {}).get(recipe["name"], {}).get("versions", {})

    return version, package, package in installed


def fetch(recipe, version, work):
    url = DISCOVERED.get(recipe["name"]) or recipe["upstream"]["asset"].format(version=version)
    target = work / pathlib.PurePosixPath(url).name

    print(f"repo: fetching {url}")
    run(["curl", "-fsSL", "--max-time", "300", "-o", str(target), url])

    digest = hashlib.sha256(target.read_bytes()).hexdigest()
    print(f"repo: sha256 {digest}  {target.name}")

    return target, digest


def fetch_files(recipe, work):
    """Download pinned raw files into source/ and verify their checksums."""
    entries = recipe["upstream"].get("files")
    if not isinstance(entries, list) or not entries:
        die(f"{recipe['name']}: upstream.files must be a non-empty list")

    destination = work / "source"
    destination.mkdir(parents=True, exist_ok=True)
    seen = set()
    combined = hashlib.sha256()

    for entry in entries:
        if not isinstance(entry, dict):
            die(f"{recipe['name']}: upstream.files entries must be mappings")

        url = entry.get("url")
        expected = entry.get("sha256")
        name = entry.get("name") or (
            pathlib.PurePosixPath(url).name if isinstance(url, str) else None)

        if not isinstance(url, str) or not url:
            die(f"{recipe['name']}: upstream.files entry needs a url")
        if not isinstance(expected, str) or not re.fullmatch(r"[0-9a-f]{64}", expected):
            die(f"{recipe['name']}: upstream.files entry needs a 64-digit sha256")
        if (not isinstance(name, str) or not name or
                "/" in name or name in (".", "..")):
            die(f"{recipe['name']}: invalid upstream file name {name!r}")
        if name in seen:
            die(f"{recipe['name']}: duplicate upstream file name {name!r}")
        seen.add(name)

        target = destination / name
        print(f"repo: fetching {url}")
        run(["curl", "-fsSL", "--max-time", "300", "-o", str(target), url])

        digest = hashlib.sha256(target.read_bytes()).hexdigest()
        print(f"repo: sha256 {digest}  {name}")
        if digest != expected:
            die(f"{recipe['name']}: sha256 mismatch for {name}: "
                f"{digest} (expected {expected})")

        combined.update(name.encode())
        combined.update(digest.encode())

    return combined.hexdigest()


def unpack(archive, work):
    destination = work / "source"
    destination.mkdir()

    if archive.suffix in (".xz", ".bz2", ".gz"):
        command = ["tar", "-xf", str(archive), "-C", str(destination), "--strip-components=1"]
    elif archive.suffix == ".pem":
        # Data packages (the CA bundle) fetch a single file, not an archive.
        shutil.copyfile(archive, destination / archive.name)
        return destination
    else:
        die(f"unsupported archive: {archive.name}")

    run(command)

    return destination


def stage(recipe, work, source, staging):
    """Copy the recipe's declared artifacts into the package root.

    Each entry names a glob under `work` (or `source`), the destination in the
    package, and optionally a file mode.  An entry marked `optional: true` is
    skipped when its pattern matches nothing.  A destination without a suffix
    is a directory; one with a suffix is the file's exact path.
    """
    for entry in recipe.get("install", []):
        if entry.get("base") == "source":
            base = source
        elif entry.get("base") == "recipe":
            base = recipe["directory"]
        else:
            base = work
        matches = sorted(base.glob(entry["from"]))

        if not matches:
            if entry.get("optional"):
                continue

            die(f"install pattern matched nothing: {entry['from']}")

        target = staging / entry["to"]
        trailing_slash = entry["to"].endswith("/")
        mode = int(entry["mode"], 8) if entry.get("mode") else None

        for match in matches:
            if match.is_dir():
                for item in sorted(match.rglob("*")):
                    if item.is_dir():
                        continue
                    destination = target / item.relative_to(match)
                    destination.parent.mkdir(parents=True, exist_ok=True)
                    shutil.copyfile(item, destination)
                    if mode:
                        destination.chmod(mode)
                continue

            destination = target / match.name if trailing_slash else target
            destination.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(match, destination)
            if mode:
                destination.chmod(mode)


def build(name, config, force=False):
    recipe = load_recipe(name)
    repo = ROOT
    arch = config["arch"]

    if arch not in recipe["architectures"]:
        print(f"repo: {name} does not support {arch}; skipping")
        return None

    toolchain = resolve_toolchain(arch, config)

    index = load_index_repo(repo, arch)
    upstream, version, present = newest(recipe, index, config)

    if present and not force:
        print(f"repo: {name} {version} is already indexed for {arch} "
              "(use --force to rebuild)")
        return None

    work = pathlib.Path(tempfile.mkdtemp(prefix=f"repo-{name}-"))
    staging = work / "staging"
    staging.mkdir()

    try:
        kind = recipe.get("upstream", {}).get("kind")
        if kind == "vendored":
            digest = None
            source = pathlib.Path(expand(recipe["upstream"]["path"], os.environ))
        elif kind == "files":
            digest = fetch_files(recipe, work)
            source = work / "source"
        else:
            archive, digest = fetch(recipe, upstream, work)
            source = unpack(archive, work)

        prefix = work / "prefix"
        prefix.mkdir()

        requires = list(recipe.get("build_requires", []))

        if requires:
            run([config["astia"]["pkg"], "--root", str(prefix), "--arch", arch,
                 "-s", "--repo", f"file://{ROOT}"])

            for requirement in requires:
                # pkg resolves the newest version; the recipe constraint is
                # metadata for the published manifest, not an operand.
                run([config["astia"]["pkg"], "--root", str(prefix),
                     "--arch", arch, "-i", requirement.split()[0]])

        # The host GNU ld has no emulation for a cross target, and the
        # component builds invoke "$clang" (quoted), so the linker choice
        # cannot ride in CLANG as extra words: hand them a wrapper instead.
        # It only adds the flag on link steps, which some builds run with
        # -Werror -Wunused-command-line-argument.
        clang = toolchain["cc"]
        if arch != "x86_64":
            wrapper = work / "clang"
            quoted = shlex.quote(clang)
            wrapper.write_text(
                '#!/bin/sh\n'
                'for arg in "$@"; do\n'
                '    case "$arg" in\n'
                '        -c|-E|-S|-M|-MM)\n'
                f'            exec {quoted} "$@" ;;\n'
                '    esac\n'
                'done\n'
                f'exec {quoted} -fuse-ld=lld "$@"\n'
            )
            wrapper.chmod(0o755)
            clang = str(wrapper)

        environment = os.environ.copy()
        if toolchain["path"]:
            environment["PATH"] = os.pathsep.join(
                toolchain["path"] + [environment.get("PATH", "")])
        environment.update({
            "PREFIX": str(prefix),
            "SOURCE": str(source),
            "WORK": str(work),
            "STAGING": str(staging),
            "VERSION": version,
            "UPSTREAM_VERSION": upstream,
            "ASTIA_ROOT": config["astia"]["root"],
            # A toolchain may name a seeded sysroot/startup object (the
            # riscv64 and ppc32 libc seeds, or the x86_64 integration image);
            # otherwise the dependencies installed into this prefix are the
            # target sysroot and libc supplies its own crt0.
            "ASTIA_SYSROOT": toolchain["sysroot"] or str(prefix),
            "ASTIA_CRT0": toolchain["crt0"] or str(prefix / "lib/crt0.o"),
            "ASTIA_ARCH": arch,
            "CLANG": clang,
        })
        if toolchain["gcc"]:
            environment["ASTIA_GCC"] = toolchain["gcc"]

        run(["sh", str(recipe["directory"] / "build.sh")], env=environment)

        drives = recipe_drives(recipe, source)

        stage(recipe, work, source, staging)

        (repo / arch).mkdir(exist_ok=True)

        command = [sys.executable, str(ROOT / "tools/make-package.py"),
                   "--root", str(staging), "--name", name, "--version", version,
                   "--out", str(repo / arch)]
        if recipe.get("summary"):
            command += ["--summary", recipe["summary"]]
        if recipe.get("license"):
            command += ["--license", recipe["license"]]

        known = {path.parent.name
                 for path in (ROOT / "recipes").glob("*/package.yaml")}
        for requirement in recipe_depends(name, recipe, known):
            command += ["--dep", requirement]

        for drive in drives:
            command += ["--drive", json.dumps(drive, sort_keys=True,
                                               separators=(",", ":"))]

        for user in recipe.get("users", []):
            spec = "{name}:{group}:{home}:{shell}".format(**user)
            if user.get("system"):
                spec += ":system"
            command += ["--user", spec]

        for entry in recipe.get("install", []):
            if entry.get("config"):
                command += ["--config", entry["to"]]

        entry = json.loads(run(command, text=True, stdout=subprocess.PIPE).stdout)

        index_command = [sys.executable, str(ROOT / "tools/make-index.py"),
                         "--repo", str(repo), "--arch", arch, "--name", "astia"]
        if arch != "x86_64":
            # A bring-up architecture may publish only part of a group.
            index_command.append("--allow-missing-groups")
        run(index_command)

        print(f"repo: built {name} {version} ({entry['size']} bytes, {entry['sha256'][:12]}…)")

        return {"name": name, "version": version, "upstream": upstream, "digest": digest}
    finally:
        shutil.rmtree(work, ignore_errors=True)


def verify(name, config):
    recipe = load_recipe(name)
    arch = config["arch"]
    index = load_index_repo(ROOT, arch)
    versions = index.get("packages", {}).get(name, {}).get("versions", {})

    if not versions:
        die(f"{name} is not indexed")

    version = sorted(versions, key=semver_key)[-1]
    root = pathlib.Path(tempfile.mkdtemp(prefix=f"verify-{name}-"))

    try:
        run([config["astia"]["pkg"], "--root", str(root), "--arch", config["arch"],
             "-s", "--repo", f"file://{ROOT}"])
        run([config["astia"]["pkg"], "--root", str(root), "-i", name])

        if recipe.get("file"):
            artifact = root / recipe["file"]

            if not artifact.is_file():
                die(f"verify: {artifact} was not installed")

            run([config["astia"]["pkg"], "--root", str(root), "-r", name])
            print(f"repo: verified {name} {version} (install, file, remove)")

            return

        if recipe.get("script"):
            binary = root / recipe.get("binary", f"bin/{name}")

            if not binary.is_file():
                die(f"verify: {binary} was not installed")

            run([config["astia"]["pkg"], "--root", str(root), "-r", name])
            print(f"repo: verified {name} {version} (install, script, remove)")

            return

        targets = recipe.get("verify")

        if targets:
            for relative in targets:
                binary = root / relative

                if not binary.is_file():
                    die(f"verify: {relative} was not installed")

                header = run(["readelf", "-l", str(binary)], text=True,
                             stdout=subprocess.PIPE).stdout

                if "/lib/ld.astia.so" not in header:
                    die(f"verify: {binary} is not an Astia dynamic executable")

                header = run(["readelf", "-h", str(binary)], text=True,
                             stdout=subprocess.PIPE).stdout

                # ppc32 has no PIE support yet: the sysroot startup object
                # is not position independent, so its executables are EXEC.
                if arch != "ppc32" and "DYN" not in header:
                    die(f"verify: {binary} is not a PIE")
        else:
            binary = root / recipe.get("binary", f"bin/{name}")

            if binary.is_file():
                if recipe.get("static"):
                    header = run(["readelf", "-h", str(binary)], text=True,
                                 stdout=subprocess.PIPE).stdout

                    if "ELF" not in header:
                        die(f"verify: {binary} is not an ELF executable")
                else:
                    header = run(["readelf", "-l", str(binary)], text=True,
                                 stdout=subprocess.PIPE).stdout

                    if "/lib/ld.astia.so" not in header:
                        die(f"verify: {binary} is not an Astia dynamic executable")
            else:
                library = root / recipe.get("library", f"lib/lib{name}.so")

                if not library.is_file():
                    die(f"verify: neither bin/{name} nor lib/lib{name}.so was installed")

                header = run(["readelf", "-d", str(library)], text=True,
                             stdout=subprocess.PIPE).stdout

                if "SONAME" not in header:
                    die(f"verify: {library} has no SONAME")

        run([config["astia"]["pkg"], "--root", str(root), "-r", name])
        print(f"repo: verified {name} {version} (install, ELF interpreter, remove)")
    finally:
        shutil.rmtree(root, ignore_errors=True)


@dataclass(frozen=True)
class DependencyCheckResult:
    arch: str
    dependent: str
    status: str
    detail: str = ""

    def report(self):
        if self.status == "skip":
            if self.dependent:
                return (f"repo: dependency check: skip {self.arch}/{self.dependent} "
                        f"({self.detail})")
            return f"repo: dependency check: skip {self.arch} ({self.detail})"
        if self.status == "ok":
            return (f"repo: dependency check: {self.arch}/{self.dependent} "
                    f"ok ({self.detail})")
        return (f"repo: dependency check: {self.arch}/{self.dependent} "
                f"FAILED: {self.detail}")


def _pkg_error(result):
    text = (result.stderr or "").strip() or (result.stdout or "").strip()
    lines = [line.strip() for line in text.splitlines() if line.strip()]
    message = " | ".join(lines)
    return message[-500:] if len(message) > 500 else message


def _pkg_check(config, root, arch, operands):
    command = [config["astia"]["pkg"], "--root", str(root), "--arch", arch,
               *operands]
    try:
        result = subprocess.run(command, text=True, stdout=subprocess.PIPE,
                                stderr=subprocess.PIPE)
    except OSError as error:
        return False, str(error)
    if result.returncode != 0:
        return False, _pkg_error(result) or f"pkg exited with status {result.returncode}"
    return True, ""


def _resolve_index_version(index, name, constraints):
    versions = index.get("packages", {}).get(name, {}).get("versions", {})
    constraints = [constraint for constraint in constraints if constraint]
    candidates = []

    for text in versions:
        try:
            version = parse_version(text)
        except ValueError:
            continue
        try:
            if all(satisfies(version, constraint) for constraint in constraints):
                candidates.append((version, text))
        except ValueError as error:
            return None, f"invalid constraint: {error}"

    if not candidates:
        if constraints:
            return None, (f"no version of {name} satisfies "
                          f"{', '.join(constraints)}")
        return None, f"{name} has no indexed versions"

    return max(candidates, key=lambda item: item[0])[1], None


def _check_dependent_arch(config, arch, dependent, name, build_requirements,
                          installed, index):
    checks = []
    version = None
    raw = ", ".join(sorted({requirement.raw
                            for requirement in build_requirements}))

    if build_requirements:
        constraints = [requirement.constraint
                       for requirement in build_requirements]
        version, error = _resolve_index_version(index, name, constraints)
        if error:
            return DependencyCheckResult(
                arch, dependent, "failed",
                f"build_requires {raw!r}: {error}")
        checks.append("build_requires")

    if installed:
        checks.append("depends")
    else:
        checks.append("package not indexed")

    root = pathlib.Path(tempfile.mkdtemp(prefix=f"depcheck-{arch}-{dependent}-"))

    try:
        ok, error = _pkg_check(config, root, arch,
                               ["-s", "--repo", f"file://{ROOT}"])
        if not ok:
            return DependencyCheckResult(
                arch, dependent, "failed",
                f"repository sync failed: {error}")

        if version is not None:
            ok, error = _pkg_check(config, root, arch, ["-i", name, version])
            if not ok:
                return DependencyCheckResult(
                    arch, dependent, "failed",
                    f"build_requires {raw!r} could not install "
                    f"{name} {version}: {error}")

        if installed:
            ok, error = _pkg_check(config, root, arch, ["-i", dependent])
            if not ok:
                return DependencyCheckResult(
                    arch, dependent, "failed",
                    f"installing {dependent} failed: {error}")

        return DependencyCheckResult(arch, dependent, "ok", ", ".join(checks))
    finally:
        shutil.rmtree(root, ignore_errors=True)


def check_dependents(name, config, override_arch=None, published_arches=None):
    graph = RecipeGraph(load_recipes(ROOT))
    dependents = graph.reverse_dependents(name)

    if not dependents:
        print(f"repo: dependency check: no reverse dependents of {name}")
        return []

    if override_arch:
        arches = [override_arch]
    elif published_arches is not None:
        arches = sorted(set(published_arches))
    else:
        arches = selected_arches(load_recipe(name))

    tasks = []
    results = []

    for arch in arches:
        if not index_path(ROOT, arch).is_file():
            results.append(DependencyCheckResult(
                arch, "", "skip", f"{name} is not indexed (no index.json)"))
            continue

        index = load_index_repo(ROOT, arch)
        if name not in index.get("packages", {}):
            results.append(DependencyCheckResult(
                arch, "", "skip", f"{name} is not indexed"))
            continue

        for dependent in dependents:
            document = graph.recipes[dependent]
            declared = arch in recipe_arches(document)
            installed = dependent in index.get("packages", {})

            if not declared and not installed:
                continue

            requirements = []
            if declared:
                requirements = [
                    requirement
                    for requirement in graph.requirements(dependent, "build_requires")
                    if requirement.name == name
                ]

            if not installed and not requirements:
                results.append(DependencyCheckResult(
                    arch, dependent, "skip", "not indexed"))
                continue

            tasks.append((arch, dependent, requirements, installed, index))

    if tasks:
        workers = min(DEPENDENCY_CHECK_WORKERS, len(tasks))
        with ThreadPoolExecutor(max_workers=workers) as executor:
            futures = [
                executor.submit(
                    _check_dependent_arch, config, arch, dependent, name,
                    requirements, installed, index)
                for arch, dependent, requirements, installed, index in tasks
            ]
            for future in futures:
                results.append(future.result())

    results.sort(key=lambda result: (result.arch, result.dependent))
    failures = []

    for result in results:
        print(result.report())
        if result.status == "failed":
            failures.append(f"{result.arch}/{result.dependent}")

    checked = sum(1 for result in results if result.status == "ok")
    print(f"repo: dependency check: {name}: {checked} dependent check(s), "
          f"{len(failures)} failed")

    return failures


def publish(name, built, dry_run=False):
    if not built:
        return

    versions = {version for _, version in built}
    if len(versions) != 1:
        die(f"cannot publish {name} with mixed versions: "
            f"{', '.join(sorted(versions))}")

    version = built[0][1]
    arches = [arch for arch, _ in built]
    message = f"pkg({name}): {version} {'/'.join(arches)}"

    if dry_run:
        print(f"repo: would commit {message} and push")
        return

    paths = []
    for arch in arches:
        paths.append(f"{arch}/{name}.{version}.tar.gz")
        paths.append(f"{arch}/index.json")

    run(["git", "-C", str(ROOT), "add", *paths])
    run(["git", "-C", str(ROOT), "commit", "-m", message])
    run(["git", "-C", str(ROOT), "pull", "--rebase", "--autostash"])
    run(["git", "-C", str(ROOT), "push"])
    print(f"repo: published {message}")


def rollback_arch(arch):
    if not (ROOT / arch).is_dir():
        return

    run(["git", "-C", str(ROOT), "checkout", "--", arch])
    run(["git", "-C", str(ROOT), "clean", "-f", "--", arch])


def selected_arches(recipe, override=None):
    """Architectures this recipe is handled for.

    By default every architecture the recipe declares; --arch restricts the
    run to one architecture for odd cases."""
    if override:
        return [override]

    return recipe.get("architectures") or ["x86_64"]


def plan(config, override=None):
    for name in config["recipes"]:
        recipe = load_recipe(name)

        for arch in selected_arches(recipe, override):
            config["arch"] = arch
            index = load_index_repo(ROOT, arch)
            upstream, version, present = newest(recipe, index, config)
            state = "indexed" if present else "new"

            print(f"{arch:8} {name:12} {version:10} {state}  (upstream {upstream})")


def lock():
    path = ROOT / ".repo-bot.lock"

    if path.exists():
        try:
            pid = int(path.read_text().split()[0])
            os.kill(pid, 0)
        except (ValueError, ProcessLookupError, PermissionError):
            path.unlink()

    try:
        with open(path, "x") as handle:
            handle.write(f"{os.getpid()} {time.time()}\n")
    except FileExistsError:
        die("another repo.py run is active (remove .repo-bot.lock if it is stale)")

    return path


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--plan", action="store_true")
    parser.add_argument("--build", metavar="NAME")
    parser.add_argument("--all", action="store_true")
    parser.add_argument("--verify", metavar="NAME")
    parser.add_argument("--check-dependents", metavar="NAME",
                        help="verify the reverse dependents of NAME against "
                             "the current repository index using pkg")
    parser.add_argument("--publish", metavar="NAME",
                        help="build, verify and publish NAME for every "
                             "architecture its recipe declares in one commit; "
                             "failed architectures are omitted")
    parser.add_argument("--force", action="store_true")
    parser.add_argument("--arch", metavar="ARCH",
                        help="restrict the run to one architecture "
                             "(default: every architecture the recipe declares)")
    parser.add_argument("--prune", action="store_true",
                        help="keep only the newest --keep versions per package")
    parser.add_argument("--keep", type=int, default=8)
    parser.add_argument("--dry-run", action="store_true")
    parser.add_argument("--no-verify", action="store_true",
                        help="skip the native pkg install check after building "
                             "(a bring-up architecture may not publish its "
                             "whole dependency closure yet)")
    parser.add_argument("--no-dependency-check", action="store_true",
                        help="skip the automatic reverse-dependent check after "
                             "publishing a package")
    arguments = parser.parse_args()

    config = load_config()

    if arguments.plan:
        plan(config, arguments.arch)
        return

    if arguments.check_dependents:
        failures = check_dependents(arguments.check_dependents, config,
                                    override_arch=arguments.arch)
        if failures:
            die(f"dependency check failed for: {' '.join(failures)}")
        return

    if arguments.verify:
        recipe = load_recipe(arguments.verify)
        for arch in selected_arches(recipe, arguments.arch):
            config["arch"] = arch
            verify(arguments.verify, config)
        return

    if arguments.prune:
        if arguments.arch:
            arches = [arguments.arch]
        else:
            arches = sorted(entry.name for entry in ROOT.iterdir()
                            if (entry / "index.json").is_file())

        for arch in arches:
            command = [sys.executable, str(ROOT / "tools" / "prune.py"),
                       "--repo", str(ROOT), "--arch", arch,
                       "--keep", str(arguments.keep), "--orphans"]
            if not arguments.dry_run:
                command.append("--apply")
            run(command)
        return

    if arguments.build:
        names = [arguments.build]
    elif arguments.publish:
        names = [arguments.publish]
    elif arguments.all:
        names = config["recipes"]
    else:
        names = []

    if not names:
        parser.error("pick --plan, --build NAME, --all, --verify NAME or --publish NAME")

    lock_path = lock()
    failed = []
    dependency_failures = []

    try:
        for name in names:
            recipe = load_recipe(name)
            built = []

            for arch in selected_arches(recipe, arguments.arch):
                config["arch"] = arch

                try:
                    result = build(name, config, arguments.force)

                    if result is None:
                        continue

                    if not arguments.no_verify:
                        verify(name, config)
                except RepoError as error:
                    print(f"repo: {name} {arch} failed: {error}", file=sys.stderr)
                    rollback_arch(arch)
                    failed.append(f"{name}/{arch}")
                    continue

                built.append((arch, result["version"]))

            if not built:
                continue

            if arguments.dry_run:
                for arch, version in built:
                    print(f"repo: dry run, not publishing {name} {version} ({arch})")
            else:
                publish(name, built)
                if not arguments.no_dependency_check:
                    dependency_failures.extend(
                        check_dependents(
                            name, config,
                            published_arches=[arch for arch, _ in built]))
    finally:
        lock_path.unlink(missing_ok=True)

    if failed:
        die(f"failed architectures: {' '.join(failed)}")

    if dependency_failures:
        die(f"dependency check failed for: {' '.join(dependency_failures)}")


if __name__ == "__main__":
    try:
        main()
    except RepoError as error:
        print(f"repo: {error}", file=sys.stderr)
        sys.exit(1)
