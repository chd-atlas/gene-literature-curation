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

    # The four shapes below are what curator v0.1.2 (1d97e0d) `report._read_trace` (chd_curator/report.py:194-234) accepts
    # for the rows it keeps: it reads the file with splitlines() (so a trailing \r is gone), resolves a column with
    # header.index() (the first of a repeated name), refuses a row with fewer cells than the header, and strips cpus and
    # realtime before parsing them. Outcomes are literals; bin/gene-trace must not exit 0 on a trace curator refuses, nor 3
    # or 4 on one curator reads.
    def test_a_trailing_carriage_return_on_every_line_is_stripped(self):
        text = (HEAD + row("EXTRACT", "GATA4:01", "1.5s")).replace("\n", "\r\n")
        code, _, out = run(text)
        self.assertEqual(code, 0)
        self.assertEqual(out, "task_id\tstatus\trealtime\tprocess\ttag\tcpus\n1\tCOMPLETED\t1.5s\tCHD:EXTRACT\tGATA4:01\t1\n")

    def test_the_process_and_status_cells_are_stripped_as_curator_strips_them(self):
        # curator's _read_trace strips both cells before comparing (report.py:220 for the process, :218 for the status).
        text = HEAD + "1\t COMPLETED \t1.5s\t CHD:EXTRACT \tGATA4:01\t1\n"
        code, _, out = run(text)
        self.assertEqual(code, 0)
        self.assertEqual(out, text)

    def test_a_repeated_header_name_resolves_to_its_first_column(self):
        head = "task_id\tstatus\trealtime\tprocess\ttag\tcpus\ttag\n"
        code, _, out = run(head + row("EXTRACT", "GATA4:01", "1s").rstrip("\n") + "\tNKX2-5:01\n")
        self.assertEqual(code, 0)
        self.assertEqual(out.count("\n"), 2)
        self.assertEqual(run(head + row("EXTRACT", "NKX2-5:01", "1s").rstrip("\n") + "\tGATA4:01\n")[0], 3)

    def test_a_kept_row_with_fewer_cells_than_the_header_exits_4_and_writes_no_file(self):
        code, err, out = run(HEAD + "1\tCOMPLETED\t1s\tCHD:EXTRACT\tGATA4:01\n")
        self.assertEqual(code, 4)
        self.assertIsNone(out)
        self.assertIn("(GATA4:01)", err)
        self.assertIn("fewer cells than the header", err)

    def test_cpus_and_realtime_are_matched_after_stripping_spaces(self):
        code, _, out = run(HEAD + row("EXTRACT", "GATA4:01", " 1m 2.5s ", cpus=" 2 "))
        self.assertEqual(code, 0)
        self.assertEqual(out.count("\n"), 2)


if __name__ == "__main__":
    unittest.main()
