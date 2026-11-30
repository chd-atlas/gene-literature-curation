"""Tests for tests/data/e2e/spec_tool.py `package`. Run with chd-curator's interpreter (it holds ruamel):
`<chd-curator's python> -m unittest tests/test_spec_tool.py`. Skipped where ruamel.yaml is missing; CI runs it in the e2e-chain job, where curator's interpreter has it. Every file is a synthetic fixture."""
import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

try:
    import ruamel.yaml  # noqa: F401
    HAVE_RUAMEL = True
except ImportError:  # pragma: no cover
    HAVE_RUAMEL = False

TOOL = Path(__file__).resolve().parent / "data" / "e2e" / "spec_tool.py"
FILES = ["curation/.id_registry.yaml", "curation/literature/GATA4.yaml", "curation/publications.yaml"]
DIGESTS = {FILES[0]: "a" * 64, FILES[1]: None, FILES[2]: "b" * 64}


def run(package_base, base_digests=DIGESTS):
    with tempfile.TemporaryDirectory() as d:
        d = Path(d)
        (d / "spec.yaml").write_text("run: r1\ngenes:\n  GATA4: {}\n")
        package = {"symbol": "GATA4", "run_id": "r1", "atlas_commit": "c0ffee", "base": package_base,
                   "models": [{"role": "extract", "verdict": "test-backend"}]}
        (d / "package.json").write_text(json.dumps(package))
        (d / "base.json").write_text(json.dumps({"digests": base_digests}))
        done = subprocess.run([sys.executable, str(TOOL), "package", str(d / "spec.yaml"), "GATA4", str(d / "package.json"),
                               "c0ffee", "extract", str(d / "base.json")], capture_output=True, text=True)
        return done.returncode, done.stderr


@unittest.skipUnless(HAVE_RUAMEL, "ruamel.yaml is not installed")
class SpecToolPackage(unittest.TestCase):
    def test_a_base_equal_to_base_json_passes(self):
        self.assertEqual(run(dict(DIGESTS)), (0, ""))

    def test_one_altered_digest_with_the_same_keys_is_refused(self):
        altered = dict(DIGESTS, **{FILES[2]: "c" * 64})
        code, err = run(altered)
        self.assertEqual(code, 1)
        self.assertIn("base digests", err)


if __name__ == "__main__":
    unittest.main()
