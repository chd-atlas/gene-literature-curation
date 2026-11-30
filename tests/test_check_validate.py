"""Tests for bin/check-validate. Run: python3 -m unittest tests/test_check_validate.py.

Each case puts a fake atlas executable in CHD_ATLAS_CLI that prints fixed lines and exits with a fixed status. Every
line is synthetic.
"""
import os
import subprocess
import tempfile
import unittest
from pathlib import Path

TOOL = Path(__file__).resolve().parent.parent / "bin" / "check-validate"
VOID = "ERROR [LIT015] curation/literature/AAA.yaml:finding CHDA:LIT:0000001: approved content changed since approval"
OTHER = "ERROR [LIT001] curation/literature/AAA.yaml:finding CHDA:LIT:0000002: something else is wrong"


def run(output, status, args=("root",)):
    with tempfile.TemporaryDirectory() as d:
        fake = Path(d, "fake-atlas")
        fake.write_text("#!/usr/bin/env bash\ncat <<'EOT'\n" + output + "\nEOT\nexit " + str(status) + "\n")
        fake.chmod(0o755)
        env = dict(os.environ, CHD_ATLAS_CLI=str(fake))
        done = subprocess.run([str(TOOL), *args], capture_output=True, text=True, env=env)
        return done.returncode, done.stdout, done.stderr


class CheckValidate(unittest.TestCase):
    def test_a_clean_validate_exits_0(self):
        self.assertEqual(run("0 error(s)", 0)[0], 0)

    def test_only_void_approvals_exit_0_and_say_so(self):
        code, out, _ = run(VOID, 1)
        self.assertEqual(code, 0)
        self.assertIn(VOID, out)
        self.assertIn("only void approvals", out)

    def test_another_error_beside_a_void_approval_exits_1_and_names_it_on_stderr(self):
        code, _, err = run(VOID + "\n" + OTHER, 1)
        self.assertEqual(code, 1)
        self.assertIn(OTHER, err)
        self.assertNotIn(VOID, err)

    def test_exit_1_with_no_error_line_exits_1(self):
        code, _, err = run("WARNING [SCP003] nothing to see", 1)
        self.assertEqual(code, 1)
        self.assertIn("listed no error", err)

    def test_a_validate_that_exits_2_exits_2(self):
        self.assertEqual(run(VOID, 2)[0], 2)

    def test_no_argument_exits_2(self):
        self.assertEqual(run("", 0, args=())[0], 2)


if __name__ == "__main__":
    unittest.main()
