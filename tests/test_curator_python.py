"""Tests for bin/curator-python. Run: python3 -m unittest tests/test_curator_python.py. Every launcher is a stand-in file."""
import os
import subprocess
import tempfile
import unittest
from pathlib import Path

TOOL = Path(__file__).resolve().parent.parent / "bin" / "curator-python"


def make(path, text, mode=0o755):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text)
    path.chmod(mode)
    return path


def run(launcher, path=None):
    env = dict(os.environ, PATH=path if path is not None else os.environ["PATH"])
    done = subprocess.run([str(TOOL), str(launcher)], capture_output=True, text=True, env=env)
    run.stderr = done.stderr
    return done.returncode, done.stdout.strip()


class CuratorPython(unittest.TestCase):
    def setUp(self):
        self._dir = tempfile.TemporaryDirectory()
        self.d = Path(self._dir.name).resolve()

    def tearDown(self):
        self._dir.cleanup()

    def test_a_shebang_python_wins_over_the_one_beside_the_launcher(self):
        right = make(self.d / "right" / "python", "#!/bin/sh\n")
        make(self.d / "bin" / "python", "#!/bin/sh\n")
        launcher = make(self.d / "bin" / "chd-curator", f"#!{right} -s\n")
        self.assertEqual(run(launcher), (0, str(right)))

    def test_an_env_shebang_takes_the_name_after_its_options_when_that_is_a_python(self):
        make(self.d / "path" / "python3.12", "#!/bin/sh\n")
        launcher = make(self.d / "bin" / "chd-curator", "#!/usr/bin/env -S FOO=1 python3.12\n")
        self.assertEqual(run(launcher, f"{self.d / 'path'}:/usr/bin:/bin"), (0, str(self.d / "path" / "python3.12")))

    def test_an_env_name_that_is_not_a_python_falls_through_to_the_one_beside(self):
        make(self.d / "path" / "perl", "#!/bin/sh\n")
        beside = make(self.d / "bin" / "python", "#!/bin/sh\n")
        launcher = make(self.d / "bin" / "chd-curator", "#!/usr/bin/env perl\n")
        self.assertEqual(run(launcher, f"{self.d / 'path'}:/usr/bin:/bin"), (0, str(beside)))

    def test_a_non_executable_shebang_python_falls_through_to_the_one_beside(self):
        make(self.d / "gone" / "python", "#!/bin/sh\n", mode=0o644)
        beside = make(self.d / "bin" / "python", "#!/bin/sh\n")
        launcher = make(self.d / "bin" / "chd-curator", f"#!{self.d / 'gone' / 'python'}\n")
        self.assertEqual(run(launcher), (0, str(beside)))

    def test_nothing_found_prints_nothing_and_exits_1(self):
        launcher = make(self.d / "bin" / "chd-curator", "#!/bin/sh\n'''exec' /nonexistent/python \"$@\"\n' '''\n")
        self.assertEqual(run(launcher), (1, ""))

    def test_a_shebang_whose_interpreter_only_has_python_in_a_folder_name_falls_through_to_the_one_beside(self):
        make(self.d / "python3.12" / "bin" / "sh", "#!/bin/sh\n")
        beside = make(self.d / "bin" / "python", "#!/bin/sh\n")
        launcher = make(self.d / "bin" / "chd-curator", f"#!{self.d / 'python3.12' / 'bin' / 'sh'}\n")
        self.assertEqual(run(launcher), (0, str(beside)))

    def test_an_env_name_that_only_contains_python_falls_through_to_the_one_beside(self):
        make(self.d / "path" / "ipython", "#!/bin/sh\n")
        beside = make(self.d / "bin" / "python", "#!/bin/sh\n")
        launcher = make(self.d / "bin" / "chd-curator", "#!/usr/bin/env ipython\n")
        self.assertEqual(run(launcher, f"{self.d / 'path'}:/usr/bin:/bin"), (0, str(beside)))

    def test_a_missing_launcher_exits_1_and_prints_no_error(self):
        self.assertEqual(run(self.d / "no-such-launcher"), (1, ""))
        self.assertEqual(run.stderr, "")


if __name__ == "__main__":
    unittest.main()
