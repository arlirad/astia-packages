#!/usr/bin/env python3
"""Hardware match metadata shared by package archive and index tooling.

A package's ``drives`` list uses the same structured match schema as a kernel
module's ``module.yaml`` (see astiakrn's ``tools/devd_manifest.py``).  Values
are normalized to lowercase hexadecimal strings so the JSON metadata is
deterministic and readable.
"""

from __future__ import annotations

import json
import re

BUSES = frozenset({"pci", "usb", "platform"})
U16_FIELDS = ("vendor", "device")
U8_FIELDS = ("class", "subclass", "prog-if")
MATCH_KEYS = frozenset({"bus", "vendor", "device", "class", "subclass", "prog-if", "modalias"})
MODALIAS_PATTERN = re.compile(r"^[A-Za-z0-9._:*?\[\]!+/-]+$")


class DriveError(Exception):
    """A hardware match that cannot be normalized or validated."""


def _string(value, where):
    if not isinstance(value, str):
        raise DriveError(f"{where}: expected a string")

    return value


def _integer(value, where, minimum, maximum, width):
    if isinstance(value, bool):
        raise DriveError(f"{where}: expected an integer")

    if isinstance(value, int):
        number = value
    elif isinstance(value, str):
        try:
            number = int(value, 0)
        except ValueError as error:
            raise DriveError(f"{where}: expected an integer") from error
    else:
        raise DriveError(f"{where}: expected an integer")

    if number < minimum or number > maximum:
        raise DriveError(f"{where}: {number} is outside {minimum}..{maximum}")

    return f"0x{number:0{width}x}"


def normalize_entry(entry, where="drive"):
    """Validate one drive match and return its canonical dictionary."""
    if not isinstance(entry, dict):
        raise DriveError(f"{where}: expected an object")

    unknown = set(entry) - MATCH_KEYS
    if unknown:
        raise DriveError(f"{where}: unknown key(s): {', '.join(sorted(unknown))}")

    if "modalias" in entry:
        if len(entry) != 1:
            raise DriveError(f"{where}: modalias cannot be combined with other keys")

        modalias = _string(entry["modalias"], f"{where}.modalias")
        if not MODALIAS_PATTERN.fullmatch(modalias):
            raise DriveError(f"{where}.modalias: invalid characters")

        return {"modalias": modalias}

    bus = entry.get("bus")
    if bus not in BUSES:
        raise DriveError(f"{where}.bus: expected one of {', '.join(sorted(BUSES))}")

    result = {"bus": bus}

    for field in U16_FIELDS:
        if field in entry:
            result[field] = _integer(entry[field], f"{where}.{field}", 0, 0xFFFF, 4)

    for field in U8_FIELDS:
        if field in entry:
            result[field] = _integer(entry[field], f"{where}.{field}", 0, 0xFF, 2)

    if bus == "platform" and len(result) != 1:
        raise DriveError(f"{where}: only bus is supported for {bus}")

    return result


def normalize_drives(entries, where="drives"):
    """Validate a list of alternative drive matches."""
    if not isinstance(entries, list):
        raise DriveError(f"{where}: expected an array")

    result = []
    for index, entry in enumerate(entries):
        normalized = normalize_entry(entry, f"{where}[{index}]")
        if normalized in result:
            raise DriveError(f"{where}: duplicate match entry {index}")
        result.append(normalized)

    return result


def parse_drive_json(text, where="--drive"):
    """Parse one JSON match object passed on the command line."""
    try:
        entry = json.loads(text)
    except json.JSONDecodeError as error:
        raise DriveError(f"{where}: invalid JSON: {error.msg}") from error

    return normalize_entry(entry, where)
