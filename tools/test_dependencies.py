#!/usr/bin/env python3
"""Unit tests for tools/dependencies.py."""

import pathlib
import sys
import tempfile
import textwrap
import unittest

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))

import dependencies


def write_recipe(root, name, text):
    directory = pathlib.Path(root) / "recipes" / name
    directory.mkdir(parents=True)
    (directory / "package.yaml").write_text(textwrap.dedent(text).lstrip())


class RequirementTests(unittest.TestCase):
    def test_parse_requirement(self):
        requirement = dependencies.parse_requirement("libc >=0.1.35")
        self.assertEqual(requirement.name, "libc")
        self.assertEqual(requirement.constraint, ">=0.1.35")
        self.assertEqual(requirement.raw, "libc >=0.1.35")

        bare = dependencies.parse_requirement("zlib")
        self.assertEqual(bare.name, "zlib")
        self.assertEqual(bare.constraint, "")

    def test_invalid_requirement(self):
        with self.assertRaises(ValueError):
            dependencies.parse_requirement("-libc")
        with self.assertRaises(ValueError):
            dependencies.parse_requirement("libc >=")
        with self.assertRaises(ValueError):
            dependencies.parse_requirement("libc >=banana")

    def test_constraints(self):
        self.assertTrue(dependencies.satisfies("0.1.46", ">=0.1.35"))
        self.assertFalse(dependencies.satisfies("0.1.34", ">=0.1.35"))
        self.assertTrue(dependencies.satisfies("1.2.3", ">=1.2.0, <2.0.0"))
        self.assertFalse(dependencies.satisfies("2.0.0", ">=1.2.0, <2.0.0"))
        self.assertTrue(dependencies.satisfies("1.2.3", "1.2.3"))
        self.assertFalse(dependencies.satisfies("1.2.4", "1.2.3"))
        self.assertTrue(dependencies.satisfies("1.2.3-rc.1", "<1.2.3"))
        self.assertFalse(dependencies.satisfies("1.2.3-rc.1", ">=1.2.3"))

    def test_version_ordering(self):
        self.assertLess(dependencies.parse_version("0.1.9"),
                        dependencies.parse_version("0.1.10"))
        self.assertLess(dependencies.parse_version("1.2.3-alpha"),
                        dependencies.parse_version("1.2.3"))
        self.assertLess(dependencies.parse_version("1.2.3-alpha"),
                        dependencies.parse_version("1.2.3-beta"))
        self.assertLess(dependencies.parse_version("1.2.3-alpha.2"),
                        dependencies.parse_version("1.2.3-alpha.10"))


class GraphTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.root = pathlib.Path(self.temporary.name)

    def tearDown(self):
        self.temporary.cleanup()

    def test_reverse_dependents_cover_both_fields(self):
        write_recipe(self.root, "libc", """
            name: libc
            architectures: [x86_64]
        """)
        write_recipe(self.root, "tool", """
            name: tool
            architectures: [x86_64]
            depends:
              - libc >=0.1.35
        """)
        write_recipe(self.root, "buildtool", """
            name: buildtool
            architectures: [x86_64]
            build_requires:
              - libc
        """)

        graph, problems = dependencies.check_recipes(self.root)
        self.assertEqual(problems, [])
        self.assertEqual(graph.reverse_dependents("libc"), ["buildtool", "tool"])
        self.assertEqual(graph.reverse_dependents("tool"), [])

    def test_module_infers_matching_firmware_dependency(self):
        write_recipe(self.root, "firmwarefoo", """
            name: firmwarefoo
            architectures: [x86_64]
        """)
        write_recipe(self.root, "modfoo", """
            name: modfoo
            architectures: [x86_64]
            depends:
              - modeth
        """)
        write_recipe(self.root, "modeth", """
            name: modeth
            architectures: [x86_64]
        """)

        graph, problems = dependencies.check_recipes(self.root)
        self.assertEqual(problems, [])
        self.assertEqual(graph.reverse_dependents("firmwarefoo"), ["modfoo"])
        self.assertEqual(
            [requirement.name for requirement in graph.requirements("modfoo", "depends")],
            ["modeth", "firmwarefoo"])

    def test_explicit_firmware_dependency_is_not_duplicated(self):
        write_recipe(self.root, "firmwarefoo", """
            name: firmwarefoo
            architectures: [x86_64]
        """)
        write_recipe(self.root, "modfoo", """
            name: modfoo
            architectures: [x86_64]
            depends:
              - firmwarefoo >=1.0.0
        """)

        graph, problems = dependencies.check_recipes(self.root)
        self.assertEqual(problems, [])
        requirements = graph.requirements("modfoo", "depends")
        self.assertEqual(len(requirements), 1)
        self.assertEqual(requirements[0].constraint, ">=1.0.0")

    def test_no_firmware_recipe_means_no_inferred_dependency(self):
        write_recipe(self.root, "modfoo", """
            name: modfoo
            architectures: [x86_64]
        """)

        graph, problems = dependencies.check_recipes(self.root)
        self.assertEqual(problems, [])
        self.assertEqual(graph.requirements("modfoo", "depends"), ())

    def test_unknown_dependency(self):
        write_recipe(self.root, "tool", """
            name: tool
            architectures: [x86_64]
            depends:
              - missing >=1.0.0
        """)

        _, problems = dependencies.check_recipes(self.root)
        self.assertEqual(len(problems), 1)
        self.assertIn("unknown recipe", problems[0])
        self.assertIn("missing", problems[0])

    def test_unknown_build_requirement(self):
        write_recipe(self.root, "tool", """
            name: tool
            architectures: [x86_64]
            build_requires:
              - missing
        """)

        _, problems = dependencies.check_recipes(self.root)
        self.assertEqual(len(problems), 1)
        self.assertIn("build_requires", problems[0])
        self.assertIn("missing", problems[0])

    def test_cycle(self):
        write_recipe(self.root, "first", """
            name: first
            architectures: [x86_64]
            depends:
              - second
        """)
        write_recipe(self.root, "second", """
            name: second
            architectures: [x86_64]
            build_requires:
              - first
        """)

        _, problems = dependencies.check_recipes(self.root)
        self.assertEqual(len(problems), 1)
        self.assertIn("dependency cycle", problems[0])

    def test_invalid_constraint(self):
        write_recipe(self.root, "libc", """
            name: libc
            architectures: [x86_64]
        """)
        write_recipe(self.root, "tool", """
            name: tool
            architectures: [x86_64]
            depends:
              - libc >=nope
        """)

        _, problems = dependencies.check_recipes(self.root)
        self.assertEqual(len(problems), 1)
        self.assertIn("invalid constraint", problems[0])

    def test_repository_recipes_are_valid(self):
        _, problems = dependencies.check_recipes()
        self.assertEqual(problems, [])


if __name__ == "__main__":
    unittest.main()
