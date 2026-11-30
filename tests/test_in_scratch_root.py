"""Tests for bin/in-scratch-root. Run: python3 -m unittest tests/test_in_scratch_root.py. A stub chd-curator records its arguments."""
import os
import subprocess
import tempfile
import unittest
from pathlib import Path

TOOL = Path(__file__).resolve().parent.parent / "bin" / "in-scratch-root"
STUB = '#!/usr/bin/env bash\nprintf "%s\\n" "$*" >>"$STUB_LOG"\n'


def run(*args):
    with tempfile.TemporaryDirectory() as d:
        stub = Path(d, "chd-curator")
        stub.write_text(STUB)
        stub.chmod(0o755)
        log = Path(d, "log")
        env = dict(os.environ, PATH=f"{d}:{os.environ['PATH']}", STUB_LOG=str(log))
        work = Path(d, "work")
        work.mkdir()
        done = subprocess.run([str(TOOL), "--atlas", "/atlas", "--gene", "GATA4", *args, "--", "true"],
                              cwd=work, env=env, capture_output=True, text=True)
        return done.returncode, done.stderr, log.read_text().splitlines()


class InScratchRoot(unittest.TestCase):
    # On bash 4.4 and later an empty array expands to nothing under `set -u`; before that it is an unbound variable. The
    # workstation's bash (5.1) cannot show the failure, so this pins the working case, not the old shell's refusal.
    def test_no_state_folder_runs_scratch_root_without_a_state_argument(self):
        code, err, calls = run()
        self.assertEqual((code, err), (0, ""))
        self.assertEqual(calls, ["scratch-root --atlas /atlas --dest root --gene GATA4"])

    def test_each_state_folder_is_passed_on(self):
        code, _, calls = run("--state", "a b", "--state", "c")
        self.assertEqual(code, 0)
        self.assertEqual(calls, ["scratch-root --atlas /atlas --dest root --gene GATA4 --state a b --state c"])


if __name__ == "__main__":
    unittest.main()
