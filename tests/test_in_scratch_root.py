"""Tests for bin/in-scratch-root. Run: python3 -m unittest tests/test_in_scratch_root.py. A stub chd-curator records its arguments."""
import os
import subprocess
import tempfile
import unittest
from pathlib import Path

TOOL = Path(__file__).resolve().parent.parent / "bin" / "in-scratch-root"
STUB = '#!/usr/bin/env bash\nprintf "%s\\n" "$*" >>"$STUB_LOG"\n'


def run(*args, command=("true",)):
    with tempfile.TemporaryDirectory() as d:
        stub = Path(d, "chd-curator")
        stub.write_text(STUB)
        stub.chmod(0o755)
        log = Path(d, "log")
        env = dict(os.environ, PATH=f"{d}:{os.environ['PATH']}", STUB_LOG=str(log))
        work = Path(d, "work")
        work.mkdir()
        done = subprocess.run([str(TOOL), "--atlas", "/atlas", "--gene", "GATA4", *args, "--", *command],
                              cwd=work, env=env, capture_output=True, text=True)
        ran = sorted(p.name for p in work.iterdir())
        return done.returncode, done.stderr, log.read_text().splitlines(), ran


class InScratchRoot(unittest.TestCase):
    # On bash 4.4 and later an empty array expands to nothing under `set -u`; before that it is an unbound variable. The
    # workstation's bash (5.1) cannot show the failure, so this pins the working case, not the old shell's refusal.
    def test_no_state_folder_runs_scratch_root_without_a_state_argument(self):
        code, err, calls, _ = run()
        self.assertEqual((code, err), (0, ""))
        self.assertEqual(calls, ["scratch-root --atlas /atlas --dest root --gene GATA4"])

    def test_each_state_folder_is_passed_on(self):
        code, _, calls, _ = run("--state", "a b", "--state", "c")
        self.assertEqual(code, 0)
        self.assertEqual(calls, ["scratch-root --atlas /atlas --dest root --gene GATA4 --state a b --state c"])

    def test_the_commands_run_in_order_and_the_state_is_exported_after_the_last(self):
        code, _, calls, ran = run("--run", "r1", "--dest", "out", command=("touch", "one", "::", "cp", "one", "two"))
        self.assertEqual((code, ran), (0, ["one", "two"]))
        self.assertEqual([c.split()[0] for c in calls], ["scratch-root", "export-state"])

    # SEARCH, MERGE and CHECKS each run two or three curator commands this way: the task must end with the status of the one that
    # failed (75 drops the gene, 2 stops the run), and nothing after it may run or export a half-made state.
    def test_a_failing_command_ends_the_task_with_its_own_status(self):
        for status in (1, 2, 75):
            with self.subTest(status=status):
                code, _, calls, ran = run("--run", "r1", "--dest", "out",
                                          command=("bash", "-c", f"exit {status}", "::", "touch", "ran"))
                self.assertEqual((code, ran), (status, []))
                self.assertEqual([c.split()[0] for c in calls], ["scratch-root"])


if __name__ == "__main__":
    unittest.main()
