"""Tests for the site-file defaults in nextflow.config. Run: python3 -m unittest tests/test_site_defaults.py.
Every run is `nextflow run` of a one-line script that prints `params`, against a copy of this pipeline's own
nextflow.config (its plugins block removed, so nothing is downloaded) and conf/. The JVM's user.home is a decoy folder
(NXF_OPTS), so the owner's real site file is never read; the decoy holds the default site file the tests plant.
NXF_OFFLINE keeps every run off the network. A command-line flag is the only way to reach `params` the way a user does,
which is why this is `nextflow run` and not `nextflow config` (that command takes no flags)."""
import json
import os
import re
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

SITE = """\
reviewer: Site Reviewer
atlas: ~/atlas-checkout
results: ~/runs
cluster:
  host: cluster.example.invalid
  folder: $WORK/runs
  partition: cpu.p
  memory: 200G
  max_hours: 1.5
  llama_server: $WORK/llama-server
  model_file: $WORK/model-00001-of-00002.gguf
  modules: [toolchain/1.0, other/2]
"""


class SiteDefaults(unittest.TestCase):
    def setUp(self):
        self._dir = tempfile.TemporaryDirectory()
        self.d = Path(self._dir.name).resolve()
        self.home = self.d / "home"
        (self.home / ".config" / "chd-curator").mkdir(parents=True)
        (self.home / ".config" / "chd-curator" / "site.yaml").write_text(SITE)
        self.proj = self.d / "proj"
        self.proj.mkdir()
        text = (ROOT / "nextflow.config").read_text()
        text = re.sub(r"plugins \{[^}]*\}", "", text)
        (self.proj / "nextflow.config").write_text(text)
        shutil.copytree(ROOT / "conf", self.proj / "conf")
        (self.proj / "main.nf").write_text("workflow { println 'PARAMS=' + groovy.json.JsonOutput.toJson(params) }\n")

    def tearDown(self):
        self._dir.cleanup()

    def params(self, *flags, site_env="unset"):
        env = dict(os.environ, NXF_OFFLINE="true", NXF_HOME=str(self.d / "nxf-home"),
                   NXF_OPTS=f"-Duser.home={self.home}", NXF_VER=os.environ.get("NXF_VER", "25.10.4"))
        env["CHD_ATLAS_ROOT"] = "/env/atlas"   # the nf-test suites export it: no parameter may come from it
        env.pop("CHD_CURATOR_SITE", None)
        if site_env != "unset":
            env["CHD_CURATOR_SITE"] = site_env
        done = subprocess.run(["nextflow", "run", "main.nf", *flags], cwd=self.proj, capture_output=True, text=True, env=env)
        self.assertEqual(done.returncode, 0, done.stdout + done.stderr)
        # 26.x prints its "Downloading nextflow dependencies" progress on the same line, so the marker is searched, not anchored
        line = [x for x in done.stdout.splitlines() if "PARAMS=" in x][0]
        return json.loads(line[line.index("PARAMS=") + len("PARAMS="):])

    def test_the_default_file_fills_the_params(self):
        p = self.params("--gene", "TBX20")
        h = str(self.home)
        self.assertEqual(p["site_config"], f"{h}/.config/chd-curator/site.yaml")
        self.assertEqual((p["reviewer"], p["atlas"], p["outdir"]), ("Site Reviewer", f"{h}/atlas-checkout", f"{h}/runs/TBX20"))
        self.assertEqual((p["cluster_host"], p["cluster_dir"], p["cluster_partition"], p["cluster_memory"]),
                         ("cluster.example.invalid", "$WORK/runs", "cpu.p", "200G"))
        self.assertEqual((p["cluster_llama_server"], p["cluster_model_file"]), ("$WORK/llama-server", "$WORK/model-00001-of-00002.gguf"))
        self.assertEqual(p["cluster_modules"], "toolchain/1.0 other/2")
        self.assertEqual(p["cluster_job_hours"], 1.5)
        self.assertEqual(p["cluster_max_hours"], 24)

    def test_the_cluster_curator_defaults_to_where_check_setup_installs_it(self):
        p = self.params()
        # <folder>/curator-<the pin's first 12 hex>/bin/chd-curator, with the folder as the site wrote it ($WORK/ is the cluster's to expand)
        self.assertEqual(p["cluster_curator"], f"$WORK/runs/curator-{p['curator_commit'][:12]}/bin/chd-curator")
        self.assertEqual(len(p["curator_commit"]), 40)
        # no folder, no default: CLUSTER_ASK then refuses naming params.cluster_curator
        (self.home / ".config" / "chd-curator" / "site.yaml").write_text("reviewer: R\ncluster:\n  host: h.example.invalid\n")
        self.assertIsNone(self.params()["cluster_curator"])
        # a flag wins, and a --cluster_dir flag moves the default with it
        self.assertEqual(self.params("--cluster_curator", "/flag/chd-curator")["cluster_curator"], "/flag/chd-curator")
        self.assertEqual(self.params("--cluster_dir", "/flag")["cluster_curator"], f"/flag/curator-{self.params()['curator_commit'][:12]}/bin/chd-curator")

    def test_a_flag_wins_over_the_file(self):
        other = self.d / "other.yaml"
        other.write_text("reviewer: Other\natlas: /elsewhere\n")
        p = self.params("--reviewer", "Flag", "--cluster_partition", "gpu.p", "--site_config", str(other))
        self.assertEqual((p["reviewer"], p["cluster_partition"]), ("Flag", "gpu.p"))
        # the explicit file is the one the other defaults come from, and it holds no cluster section
        self.assertEqual((p["site_config"], p["atlas"], p["cluster_host"], p["outdir"]), (str(other), "/elsewhere", None, None))
        # a flag given an empty file's worth of defaults still wins over a populated default file
        self.assertEqual(self.params("--atlas", "/flag-atlas")["atlas"], "/flag-atlas")

    def test_an_empty_CHD_CURATOR_SITE_reads_no_file(self):
        p = self.params(site_env="")
        self.assertEqual([p[k] for k in ("site_config", "reviewer", "atlas", "outdir", "cluster_host", "cluster_modules", "cluster_job_hours")], [None] * 7)

    def test_CHD_CURATOR_SITE_names_the_default_file(self):
        named = self.d / "named.yaml"
        named.write_text("reviewer: Named\n")
        p = self.params(site_env=str(named))
        self.assertEqual((p["site_config"], p["reviewer"]), (str(named), "Named"))
        # a named file that does not exist is no default: no site_config, nothing read
        p = self.params(site_env=str(self.d / "absent.yaml"))
        self.assertEqual((p["site_config"], p["reviewer"]), (None, None))

    def test_the_screen_route_follows_the_site_unless_a_flag_gives_it(self):
        # a site with a cluster: section runs the screen as a cluster job; any other asks the entry's own server
        self.assertEqual(self.params()["screen_route"], "cluster")
        (self.home / ".config" / "chd-curator" / "site.yaml").write_text("reviewer: R\nroles:\n  triage-screen: {use: x}\n")
        self.assertEqual(self.params()["screen_route"], "ask")
        self.assertEqual(self.params(site_env="")["screen_route"], "ask")
        (self.home / ".config" / "chd-curator" / "site.yaml").write_text(SITE)
        self.assertEqual(self.params("--screen_route", "ask")["screen_route"], "ask")
        self.assertEqual(self.params("--screen_route", "llama")["screen_route"], "llama")

    def test_a_gene_gets_its_own_run_folder_under_the_results_folder(self):
        h = str(self.home)
        # no --gene: no default, whatever the site's results says (a samplesheet run is refused without --outdir)
        self.assertIsNone(self.params()["outdir"])
        self.assertIsNone(self.params("--input", "sheet.csv")["outdir"])
        self.assertEqual(self.params("--gene", "TBX20")["outdir"], f"{h}/runs/TBX20")
        self.assertEqual(self.params("--gene", "TBX20", "--outdir", "/flag/out")["outdir"], "/flag/out")
        # a value the samplesheet schema would refuse (and one that climbs out of the folder) is never put in a path
        for bad in ("../x", "a/b", ".hidden", "a b"):
            self.assertIsNone(self.params("--gene", bad)["outdir"], bad)
        # no results in the site: no outdir, which the start-up check then refuses by name
        (self.home / ".config" / "chd-curator" / "site.yaml").write_text("reviewer: R\n")
        self.assertIsNone(self.params("--gene", "TBX20")["outdir"])

    def test_the_test_profile_takes_no_value_from_the_users_site_file(self):
        # the default file is a decoy that names everything a site can set; nothing of it may reach a test run
        p = self.params("-profile", "test")
        self.assertEqual(p["site_config"], f"{self.proj}/tests/data/e2e/site/shadow.GATA4.yaml")
        for k in ("reviewer", "atlas", "outdir", "cluster_host", "cluster_dir", "cluster_curator", "cluster_llama_server", "cluster_model_file",
                  "cluster_modules", "cluster_partition", "cluster_memory", "cluster_job_hours"):
            self.assertIsNone(p[k], k)
        self.assertEqual(p["screen_route"], "ask")
        # a flag still wins: the documented test command gives --atlas, --reviewer and --outdir
        p = self.params("-profile", "test", "--atlas", "/flag/atlas", "--reviewer", "Flag", "--outdir", "/flag/out")
        self.assertEqual((p["atlas"], p["reviewer"], p["outdir"]), ("/flag/atlas", "Flag", "/flag/out"))

    def test_tilde_paths_expand(self):
        p = self.params("--gene", "TBX20")
        self.assertTrue(p["atlas"].startswith(str(self.home) + "/") and "~" not in p["atlas"])
        self.assertTrue(p["outdir"].startswith(str(self.home) + "/") and "~" not in p["outdir"])
        # only a leading ~/ is a home: the cluster's own $WORK/ paths stay as written
        self.assertEqual(p["cluster_dir"], "$WORK/runs")

    def test_no_default_file_leaves_everything_unset(self):
        (self.home / ".config" / "chd-curator" / "site.yaml").unlink()
        p = self.params()
        self.assertEqual([p[k] for k in ("site_config", "reviewer", "outdir")], [None] * 3)

    def test_a_site_file_of_the_wrong_shape_yields_no_defaults_not_a_config_error(self):
        # the run is stopped later, by name, in PIPELINE_INITIALISATION (tests/startup.nf.test); the config must still load
        keys = ("reviewer", "atlas", "outdir", "cluster_host", "cluster_modules", "cluster_job_hours")
        site = self.home / ".config" / "chd-curator" / "site.yaml"
        for text in ("reviewer: [unclosed\n", "- a\n- b\n", "just text\n"):
            site.write_text(text)
            p = self.params()
            self.assertEqual([p[k] for k in keys], [None] * 6, text)
            self.assertEqual(p["site_config"], str(site))
        # a section of the wrong shape costs only that section
        site.write_text("reviewer: Kept\ncluster: text\nroles: [a]\n")
        p = self.params()
        self.assertEqual((p["reviewer"], p["cluster_host"], p["cluster_modules"], p["cluster_memory"]), ("Kept", None, None, None))

    def test_scalars_are_read_as_text_and_a_string_modules_is_kept(self):
        (self.home / ".config" / "chd-curator" / "site.yaml").write_text(
            "reviewer: 7\ncluster:\n  memory: 200\n  partition: 3\n  max_hours: 2\n  modules: a b\n")
        p = self.params()
        self.assertEqual((p["cluster_memory"], p["cluster_partition"], p["reviewer"]), ("200", "3", "7"))
        self.assertEqual((p["cluster_modules"], p["cluster_job_hours"]), ("a b", 2))


if __name__ == "__main__":
    unittest.main()
