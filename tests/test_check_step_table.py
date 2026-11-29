"""Tests for bin/check_step_table.py. Run: python3 -m unittest tests/test_check_step_table.py
Every module and README here is a synthetic fixture built in a temporary folder."""
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

CHECK = Path(__file__).resolve().parent.parent / "bin" / "check_step_table.py"

MODULES = {
    "alpha": "process ALPHA {\n    tag \"x\"\n    label 'process_single'\n    label 'network'\n}\n",
    "beta": "process BETA {\n    label 'process_single'\n    label 'tier_capable'   // a comment\n}\n",
    "gamma": "process GAMMA {\n    label 'process_single'\n}\n",
}
TABLE = """# Title

<!-- steps:start -->
| Process | Tier | Tier label | network | What it does |
|---|---|---|---|---|
| `ALPHA` | Code + fetch | - | yes | a |
| `BETA` | Capable model | `tier_capable` | no | b |
| `GAMMA` | Code | - | no | c |
<!-- steps:end -->
"""


def run(readme, modules=MODULES):
    with tempfile.TemporaryDirectory() as root:
        Path(root, "README.md").write_text(readme)
        for folder, text in modules.items():
            Path(root, "modules", "local", folder).mkdir(parents=True)
            Path(root, "modules", "local", folder, "main.nf").write_text(text)
        done = subprocess.run([sys.executable, str(CHECK), "--root", root], capture_output=True, text=True)
    return done.returncode, done.stderr + done.stdout


class CheckStepTable(unittest.TestCase):
    def test_a_matching_pair_exits_0(self):
        code, out = run(TABLE)
        self.assertEqual(code, 0, out)
        self.assertIn("3 processes", out)

    def test_one_label_differing_exits_1_and_names_the_row(self):
        code, out = run(TABLE.replace("`tier_capable`", "`tier_local`"))
        self.assertEqual(code, 1)
        self.assertIn("BETA", out)
        self.assertNotIn("ALPHA", out)
        self.assertNotIn("GAMMA", out)

    def test_a_wrong_tier_cell_exits_1_and_names_the_row(self):
        for name, wrong, row in [
            ("capable called code", TABLE.replace("| `BETA` | Capable model |", "| `BETA` | Code |"), "BETA"),
            ("fetch called code", TABLE.replace("| `ALPHA` | Code + fetch |", "| `ALPHA` | Code |"), "ALPHA"),
            ("code called local", TABLE.replace("| `GAMMA` | Code |", "| `GAMMA` | Local model |"), "GAMMA"),
        ]:
            with self.subTest(name):
                code, out = run(wrong)
                self.assertEqual(code, 1)
                self.assertIn(row + ": the Tier cell", out)
        # the parenthesis after Code + fetch is prose and is not compared
        self.assertEqual(run(TABLE.replace("Code + fetch", "Code + fetch (PubMed)"))[0], 0)

    def test_network_differing_exits_1_and_names_the_row(self):
        code, out = run(TABLE.replace("| - | yes |", "| - | no |"))
        self.assertEqual((code, "ALPHA" in out), (1, True))

    def test_a_module_with_no_row_and_a_row_with_no_module_are_each_named(self):
        code, out = run(TABLE.replace("| `GAMMA` | Code | - | no | c |\n", "| `DELTA` | Code | - | no | d |\n"))
        self.assertEqual(code, 1)
        self.assertIn("GAMMA: the module exists", out)
        self.assertIn("DELTA: the README table has a row", out)

    def test_unreadable_input_exits_2(self):
        for name, readme, modules in [
            ("no markers", "# no table\n", MODULES),
            ("empty table", "<!-- steps:start -->\n| Process | Tier label | network |\n|---|---|---|\n<!-- steps:end -->\n", MODULES),
            ("no modules", TABLE, {}),
            ("bad network cell", TABLE.replace("| yes |", "| maybe |"), MODULES),
        ]:
            with self.subTest(name):
                self.assertEqual(run(readme, modules)[0], 2)


if __name__ == "__main__":
    unittest.main()
