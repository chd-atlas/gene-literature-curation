"""Tests for bin/gene-trace. Run: python3 -m unittest tests/test_gene_trace.py. Every trace is a synthetic fixture."""
import subprocess
import tempfile
import unittest
from pathlib import Path

TOOL = Path(__file__).resolve().parent.parent / "bin" / "gene-trace"
HEAD = "task_id\tstatus\trealtime\tprocess\ttag\tcpus\n"


def row(proc, tag, realtime, status="COMPLETED", cpus="1"):
    return f"1\t{status}\t{realtime}\tCHD:{proc}\t{tag}\t{cpus}\n"


def run(trace_text, gene="GATA4"):
    with tempfile.TemporaryDirectory() as d:
        trace, out = Path(d, "trace.txt"), Path(d, "out.txt")
        if trace_text is not None:
            trace.write_text(trace_text)
        done = subprocess.run([str(TOOL), str(trace), gene, str(out)], capture_output=True, text=True)
        return done.returncode, done.stderr, out.read_text() if out.exists() else None


class GeneTrace(unittest.TestCase):
    def test_keeps_the_genes_completed_model_rows(self):
        code, _, out = run(HEAD + row("EXTRACT", "GATA4:01", "1.5s") + row("EXTRACT", "NKX2-5:01", "-") + row("PLACE", "GATA4", "-"))
        self.assertEqual(code, 0)
        self.assertEqual(out.count("\n"), 2)

    def test_a_kept_row_with_no_value_exits_4_writes_no_file_and_names_the_row(self):
        for name, text, column in [
            ("dash", HEAD + row("EXTRACT", "GATA4:01", "1s") + row("JUDGE", "GATA4:02", "-"), "realtime"),
            ("empty", HEAD + row("JUDGE", "GATA4:02", ""), "realtime"),
            ("bad cpus", HEAD + row("BLIND_READ", "GATA4:02", "1s", cpus="-"), "cpus"),
        ]:
            with self.subTest(name):
                code, err, out = run(text)
                self.assertEqual(code, 4)
                self.assertIsNone(out)
                self.assertIn("GATA4", err)
                self.assertIn("(GATA4:02)", err)
                self.assertIn("column " + column, err)

    def test_no_row_is_exit_3(self):
        self.assertEqual(run(HEAD + row("EXTRACT", "NKX2-5:01", "-"))[0], 3)
        self.assertEqual(run(None)[0], 3)


if __name__ == "__main__":
    unittest.main()
