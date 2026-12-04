"""Tests for tests/data/fakes/rsync's rsync_down_term walk. Run: python3 -m unittest tests/test_fake_rsync.py.

The fake TERMs the task's own shell, `bash -C -e -u -o pipefail <dir>/.command.sh`, and nothing else: a developer's shell whose command
line merely mentions .command.sh must survive. Every file here is a synthetic stand-in."""
import os
import subprocess
import tempfile
import unittest
from pathlib import Path

FAKES = Path(__file__).resolve().parent / "data" / "fakes"
COPY = 'cd "$OUT" && rsync -a testcluster:"$SRC/" .'


class FakeRsyncTerm(unittest.TestCase):
    def setUp(self):
        self._dir = tempfile.TemporaryDirectory()
        d = Path(self._dir.name).resolve()
        (d / "cluster" / ".fake").mkdir(parents=True)
        (d / "cluster" / ".fake" / "rsync_down_term").write_text("0\n")
        (d / "src").mkdir()
        (d / "src" / "a.txt").write_text("a\n")
        (d / "out").mkdir()
        self.d = d
        self.env = dict(
            os.environ,
            PATH=f"{FAKES}:{os.environ['PATH']}",
            FAKE_CLUSTER=str(d / "cluster"),
            SRC=str(d / "src"),
            OUT=str(d / "out"),
        )

    def tearDown(self):
        self._dir.cleanup()

    def survived(self, argv):
        subprocess.run(argv, env=self.env, capture_output=True, text=True, timeout=60)
        return (self.d / "marker").exists()

    def test_the_task_shell_is_termed(self):
        script = self.d / ".command.sh"
        script.write_text(f'{COPY}\necho survived > "{self.d}/marker"\n')
        self.assertFalse(self.survived(["bash", "-C", "-e", "-u", "-o", "pipefail", str(script)]))

    def test_a_shell_whose_command_line_only_mentions_command_sh_is_not_termed(self):
        body = f'{COPY}; echo survived > "{self.d}/marker"; : {self.d}/.command.sh'
        self.assertTrue(self.survived(["bash", "-c", body]))

    def test_a_shell_running_a_command_sh_with_another_flag_is_not_termed(self):
        script = self.d / ".command.sh"
        script.write_text(f'{COPY}\necho survived > "{self.d}/marker"\n')
        self.assertTrue(self.survived(["bash", "-x", str(script)]))


if __name__ == "__main__":
    unittest.main()
