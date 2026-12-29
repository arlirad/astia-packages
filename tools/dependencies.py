#!/usr/bin/env python3
"""Recipe dependency graph and constraint checks.

Parses ``depends`` and ``build_requires`` from every recipe, validates that
requirements refer to known recipes and carry parseable version constraints,
detects dependency cycles, and exposes reverse dependents for the repository
bot.
"""

import argparse
import pathlib
import re
import sys
from dataclasses import dataclass
from functools import total_ordering

import yaml

ROOT = pathlib.Path(__file__).resolve().parents[1]

FIELDS = ("depends", "build_requires")
REQUIREMENT = re.compile(r"^([A-Za-z0-9][A-Za-z0-9+_.-]*)\s*(.*)$")
RANGE = re.compile(r"^(>=|<=|>|<|=)?\s*(\S+)$")
IDENTIFIER = re.compile(r"^[0-9A-Za-z-]+$")


def _split_version(text):
    """Split a SemVer 2.0.0 string into its components, or raise ValueError."""
    text = str(text)
    if not text:
        raise ValueError("invalid version: ''")

    build = None
    pre = None

    if "+" in text:
        text, build = text.split("+", 1)

    if "-" in text:
        text, pre = text.split("-", 1)

    parts = text.split(".")

    if len(parts) != 3 or not all(part.isdigit() for part in parts):
        raise ValueError(f"invalid version: {text!r}")

    numbers = []
    for part in parts:
        if len(part) > 1 and part.startswith("0"):
            raise ValueError(f"invalid version: {text!r}")

        number = int(part)
        if number > 0xFFFFFFFF:
            raise ValueError(f"invalid version: {text!r}")
        numbers.append(number)

    def validate_identifiers(value, label, allow_leading_zeros):
        if not value:
            raise ValueError(f"invalid version: empty {label} identifier")

        identifiers = value.split(".")
        for identifier in identifiers:
            if not IDENTIFIER.match(identifier):
                raise ValueError(f"invalid version: invalid {label} identifier {identifier!r}")

            if (not allow_leading_zeros and identifier.isdigit()
                    and len(identifier) > 1 and identifier.startswith("0")):
                raise ValueError(
                    f"invalid version: numeric {label} identifier {identifier!r} "
                    "must not have leading zeros")

        return tuple(identifiers)

    prerelease = validate_identifiers(pre, "prerelease", False) if pre is not None else ()
    if build is not None:
        validate_identifiers(build, "build", True)

    return numbers[0], numbers[1], numbers[2], prerelease


def _compare_identifier(left, right):
    left_numeric = left.isdigit()
    right_numeric = right.isdigit()

    if left_numeric and right_numeric:
        left_number, right_number = int(left), int(right)
        return (left_number > right_number) - (left_number < right_number)

    if left_numeric != right_numeric:
        return -1 if left_numeric else 1

    return (left > right) - (left < right)


def _compare_prerelease(left, right):
    for left_item, right_item in zip(left, right):
        order = _compare_identifier(left_item, right_item)
        if order:
            return order

    return (len(left) > len(right)) - (len(left) < len(right))


@total_ordering
@dataclass(frozen=True)
class Version:
    major: int
    minor: int
    patch: int
    prerelease: tuple = ()

    @classmethod
    def parse(cls, text):
        major, minor, patch, prerelease = _split_version(text)
        return cls(major, minor, patch, prerelease)

    def _compare(self, other):
        for left, right in zip(
                (self.major, self.minor, self.patch),
                (other.major, other.minor, other.patch)):
            if left != right:
                return -1 if left < right else 1

        if not self.prerelease and not other.prerelease:
            return 0
        if not self.prerelease:
            return 1
        if not other.prerelease:
            return -1

        return _compare_prerelease(self.prerelease, other.prerelease)

    def __eq__(self, other):
        if not isinstance(other, Version):
            return NotImplemented
        return self._compare(other) == 0

    def __lt__(self, other):
        if not isinstance(other, Version):
            return NotImplemented
        return self._compare(other) < 0


def parse_version(text):
    return Version.parse(text)


def parse_constraint(text):
    """Parse a pkg constraint (``op? version (, op? version)*``)."""
    text = str(text).strip()
    if not text:
        raise ValueError("invalid constraint: ''")

    ranges = []
    for piece in text.split(","):
        piece = piece.strip()
        match = RANGE.match(piece)
        if match is None:
            raise ValueError(f"invalid constraint range: {piece!r}")

        operator = match.group(1) or "="
        try:
            version = Version.parse(match.group(2))
        except ValueError as error:
            raise ValueError(f"invalid constraint range: {piece!r}") from error
        ranges.append((operator, version))

    if len(ranges) > 8:
        raise ValueError("constraint has more than 8 ranges")

    return tuple(ranges)


def satisfies(version, constraint):
    if isinstance(version, str):
        version = Version.parse(version)
    if isinstance(constraint, str):
        constraint = parse_constraint(constraint)

    for operator, bound in constraint:
        order = version._compare(bound)
        satisfied = {
            "=": order == 0,
            ">": order > 0,
            ">=": order >= 0,
            "<": order < 0,
            "<=": order <= 0,
        }[operator]

        if not satisfied:
            return False

    return True


@dataclass(frozen=True)
class Requirement:
    name: str
    constraint: str
    raw: str


def parse_requirement(text):
    text = str(text).strip()
    match = REQUIREMENT.match(text)

    if match is None:
        raise ValueError(f"invalid requirement: {text!r}")

    name, constraint = match.group(1), match.group(2).strip()

    if constraint:
        parse_constraint(constraint)

    return Requirement(name, constraint, text)


def load_recipes(root=ROOT):
    recipes = {}
    directory = pathlib.Path(root) / "recipes"

    for path in sorted(directory.glob("*/package.yaml")):
        document = yaml.safe_load(path.read_text()) or {}
        if not isinstance(document, dict):
            raise ValueError(f"{path}: package.yaml must be a mapping")
        recipes[path.parent.name] = document

    return recipes


def recipe_arches(recipe):
    return recipe.get("architectures") or ["x86_64"]


def recipe_depends(name, recipe, available):
    """Return a recipe's ``depends`` plus its conventional firmware package.

    A module recipe ``mod<name>`` automatically depends on ``firmware<name>``
    when that firmware recipe exists in the repository.  An explicit mention
    keeps its constraint and is never duplicated.
    """
    values = recipe.get("depends") or []
    if not isinstance(values, list):
        return values

    result = list(values)
    if not name.startswith("mod") or len(name) == 3:
        return result

    firmware = "firmware" + name[3:]
    if firmware not in available:
        return result

    for value in result:
        try:
            if parse_requirement(value).name == firmware:
                return result
        except ValueError:
            continue

    result.append(firmware)
    return result


class RecipeGraph:
    """Dependency edges and validation results for a recipe tree."""

    def __init__(self, recipes):
        self.recipes = recipes
        self.names = frozenset(recipes)
        self._requirements = {}
        self._reverse = {}
        self._problems = []
        self._requirement_count = 0

        for recipe_name in sorted(recipes):
            self._requirements[recipe_name] = {}
            document = recipes[recipe_name]

            for field in FIELDS:
                if field == "depends":
                    values = recipe_depends(recipe_name, document, self.names)
                else:
                    values = document.get(field) or []
                if not isinstance(values, list):
                    self._problems.append(
                        f"{recipe_name}: {field} must be a list")
                    self._requirements[recipe_name][field] = ()
                    continue

                requirements = []
                for value in values:
                    try:
                        requirement = parse_requirement(value)
                    except ValueError as error:
                        self._problems.append(
                            f"{recipe_name}: {field}: {error}")
                        continue

                    if requirement.name not in self.names:
                        self._problems.append(
                            f"{recipe_name}: {field} names unknown recipe "
                            f"{requirement.name!r} ({requirement.raw!r})")

                    requirements.append(requirement)
                    self._reverse.setdefault(requirement.name, set()).add(recipe_name)
                    self._requirement_count += 1

                self._requirements[recipe_name][field] = tuple(requirements)

        for cycle in self.cycles():
            self._problems.append(f"dependency cycle: {' -> '.join(cycle)}")

    @property
    def requirement_count(self):
        return self._requirement_count

    def requirements(self, recipe, field):
        return self._requirements.get(recipe, {}).get(field, ())

    def reverse_dependents(self, name):
        return sorted(self._reverse.get(name, ()))

    def _edges(self, recipe):
        edges = set()
        for field in FIELDS:
            for requirement in self.requirements(recipe, field):
                if requirement.name in self.names:
                    edges.add(requirement.name)
        return sorted(edges)

    def cycles(self):
        found = []
        state = {}

        def visit(node, stack):
            state[node] = 1
            for neighbour in self._edges(node):
                if state.get(neighbour) == 1:
                    start = stack.index(neighbour)
                    found.append(tuple(stack[start:] + [neighbour]))
                elif state.get(neighbour) is None:
                    visit(neighbour, stack + [neighbour])
            state[node] = 2

        for recipe_name in sorted(self.names):
            if state.get(recipe_name) is None:
                visit(recipe_name, [recipe_name])

        return found

    def problems(self):
        return list(self._problems)


def check_recipes(root=ROOT):
    graph = RecipeGraph(load_recipes(root))
    return graph, graph.problems()


def main(argv=None):
    parser = argparse.ArgumentParser(
        description="Validate recipe dependency references, constraints and cycles.")
    parser.add_argument("--root", default=str(ROOT),
                        help="repository root (default: %(default)s)")
    parser.add_argument("--reverse", metavar="NAME",
                        help="also print the reverse dependents of NAME")
    arguments = parser.parse_args(argv)

    graph, problems = check_recipes(arguments.root)

    if arguments.reverse:
        for dependent in graph.reverse_dependents(arguments.reverse):
            print(dependent)

    if problems:
        for problem in problems:
            print(f"dependencies: {problem}", file=sys.stderr)
        return 1

    print(f"dependencies: {len(graph.names)} recipes, "
          f"{graph.requirement_count} requirements, graph OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
