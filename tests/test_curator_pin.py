"""The curator version is one pin: the 40-hex commit of a curator release tag. It is written in three places, and a
release bumps all three or none. Run: python3 -m unittest tests/test_curator_pin.py.
  - nextflow.config: params.curator_commit (the pipeline's own record; the cluster curator's path is built from it);
  - assets/curator-environment.yml: what `-profile conda` installs (pip, from the pinned commit);
  - .github/actions/native-env/action.yml: what CI installs for the native tests.
The container digests are separate params (an image digest is not a commit) and are not compared here."""
import re
import subprocess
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
    # The files that carry the pin, in one list: test_one_curator_pin compares exactly these, and the walk below fails when a tracked
    # file names the pin and is not here (or in EXEMPT), so neither the list nor a file's sha can drift unseen.
    COMPARED = ("nextflow.config", "assets/curator-environment.yml", ".github/actions/native-env/action.yml")
    EXEMPT = {
        "nextflow_schema.json": "the default of params.curator_commit, compared by test_schema_declares_the_pin_as_a_full_commit",
        "tests/test_curator_pin.py": "this test: it holds the pattern, not a pin",
    }

    def test_one_curator_pin(self):
        config = _one("nextflow.config", r"^\s*curator_commit\s*=\s*'" + SHA + r"'")
        shas = {path: _one(path, r"git\+https://github\.com/chd-atlas/curator@" + SHA + r"\b") for path in self.COMPARED[1:]}
        self.assertEqual(set(shas.values()) | {config}, {config}, shas)

    def _tracked_files(self):
        listed = subprocess.run(["git", "ls-files", "-z"], cwd=ROOT, capture_output=True, check=True).stdout
        return [p for p in listed.decode().split("\0") if p]

    def test_every_tracked_file_naming_the_pin_is_compared_or_exempt_and_agrees(self):
        pin = _one("nextflow.config", r"^\s*curator_commit\s*=\s*'" + SHA + r"'")
        pattern = re.compile(r"chd-atlas/curator@" + SHA + r"|" + pin)
        found, wrong = set(), []
        for rel in self._tracked_files():
            path = ROOT / rel
            try:
                text = path.read_text()
            except (UnicodeDecodeError, OSError):
                continue
            if pattern.search(text):
                found.add(rel)
            wrong += [f"{rel}: {m}" for m in re.findall(r"chd-atlas/curator@" + SHA, text) if m != pin]
        self.assertEqual(wrong, [], "a pinned reference that is not the pin of nextflow.config")
        self.assertEqual(sorted(found - set(self.COMPARED) - set(self.EXEMPT)), [], "a file names the curator pin and is neither compared nor exempt")
        self.assertEqual(sorted(set(self.COMPARED) - found), [], "a compared file no longer names the pin")

    # Every module that runs chd-curator carries the pinned environment as a directive, so `-profile conda` gives it the one pin
    # (a module without it runs the user's own curator; mutation F14 removed CLUSTER_ASK's and every test passed).
    CONDA_LINE = 'conda "${moduleDir}/../../../assets/curator-environment.yml"'
    CONDA_EXEMPT = {
        "llama_ask": "runs the curator-llama image (llama.cpp's server), which has no conda environment",
        "run_status": "only prints the failed genes' message: it runs no curator and no container",
    }

    def test_every_curator_module_carries_the_pinned_conda_environment(self):
        modules = {p.parent.name: p for p in (ROOT / "modules" / "local").glob("*/main.nf")}
        self.assertEqual(sorted(set(self.CONDA_EXEMPT) - set(modules)), [], "an exemption for a module that no longer exists")
        missing = []
        for name, path in sorted(modules.items()):
            if name in self.CONDA_EXEMPT:
                continue
            lines = [line.strip() for line in path.read_text().splitlines()]
            if self.CONDA_LINE not in lines:  # a directive on its own line, not a comment mentioning it
                missing.append(name)
        self.assertEqual(missing, [], "a module without the pinned conda directive")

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
