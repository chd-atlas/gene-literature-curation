"""The curator version is one pin: the 40-hex commit of a curator release tag. It is written in three places, and a
release bumps all three or none. Run: python3 -m unittest tests/test_curator_pin.py.
  - nextflow.config: params.curator_commit (the pipeline's own record; the cluster curator's path is built from it);
  - assets/curator-environment.yml: what `-profile conda` installs (pip, from the pinned commit);
  - .github/actions/native-env/action.yml: what CI installs for the native tests.
The container digests are separate params (an image digest is not a commit) and are not compared here."""
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SHA = r"([0-9a-f]{40})"


def _one(path: str, pattern: str) -> str:
    text = (ROOT / path).read_text()
    found = re.findall(pattern, text, re.M)
    assert len(found) == 1, f"{path}: expected exactly one match of {pattern}, found {found}"
    return found[0]


class CuratorPinTest(unittest.TestCase):
    def test_one_curator_pin(self):
        config = _one("nextflow.config", r"^\s*curator_commit\s*=\s*'" + SHA + r"'")
        env = _one("assets/curator-environment.yml", r"git\+https://github\.com/chd-atlas/curator@" + SHA + r"\b")
        action = _one(".github/actions/native-env/action.yml", r"git\+https://github\.com/chd-atlas/curator@" + SHA + r"\b")
        self.assertEqual({config, env, action}, {config})

    # The three places above are a hand-written list. This walks the repository for every file that names the pinned commit or the
    # pin pattern, so a new place (or a dropped entry in the list) cannot drift unseen.
    COMPARED = {"nextflow.config", "assets/curator-environment.yml", ".github/actions/native-env/action.yml"}
    EXEMPT = {
        "nextflow_schema.json": "the default of params.curator_commit, compared by test_schema_declares_the_pin_as_a_full_commit",
        "tests/test_curator_pin.py": "this test: it holds the pattern, not a pin",
    }
    SKIP_DIRS = {".git", "work", ".nf-test", ".nextflow", "null", "__pycache__", "node_modules"}

    def _files_naming_the_pin(self):
        pin = _one("nextflow.config", r"^\s*curator_commit\s*=\s*'" + SHA + r"'")
        pattern = re.compile(r"chd-atlas/curator@" + SHA + r"|" + pin)
        found = set()
        for path in ROOT.rglob("*"):
            rel = path.relative_to(ROOT)
            if path.is_dir() or any(part in self.SKIP_DIRS for part in rel.parts):
                continue
            try:
                text = path.read_text()
            except (UnicodeDecodeError, OSError):
                continue
            if pattern.search(text):
                found.add(rel.as_posix())
        return found

    def test_every_file_naming_the_pin_is_compared_or_exempt(self):
        found = self._files_naming_the_pin()
        self.assertEqual(sorted(found - self.COMPARED - set(self.EXEMPT)), [], "a file names the curator pin and is neither compared nor exempt")
        self.assertEqual(sorted(self.COMPARED - found), [], "a compared file no longer names the pin")

    def test_schema_declares_the_pin_as_a_full_commit(self):
        import json

        schema = json.loads((ROOT / "nextflow_schema.json").read_text())
        props = {k: v for group in schema["$defs"].values() for k, v in group.get("properties", {}).items()}
        spec = props["curator_commit"]
        config = _one("nextflow.config", r"^\s*curator_commit\s*=\s*'" + SHA + r"'")
        self.assertEqual(spec["default"], config)
        self.assertEqual(spec["pattern"], "^[0-9a-f]{40}$")


if __name__ == "__main__":
    unittest.main()
