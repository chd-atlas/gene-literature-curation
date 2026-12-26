# chd-atlas/gene-literature-curation: Output

## Introduction

This document describes what a run writes to `--outdir`. All paths are relative to it. The listings below are real: they
are `find <outdir> -type f | sort` after two native runs on the synthetic data of `tests/data/e2e`, with curator v0.1.1 and
the atlas pinned in `tests/data/e2e/atlas-commit`:

- `nextflow run . -profile test --atlas <atlas> --reviewer <name> --outdir <outdir>` (GATA4, a packaged gene);
- the same with `--input <a sheet naming NKX2-5> --site_config tests/data/e2e/site/nothing.NKX2-5.yaml`, the way
  `tests/pipeline.nf.test`'s nothing-to-read test runs it (NKX2-5, a gene with nothing to read).

Nothing is listed that those runs did not write, and nothing they wrote is left out, except that a run writes
`pipeline_info/failed_tasks.tsv` only when a task failed (neither run had a failure), and that those runs predate the rename
of the pipeline: they wrote `literature-pipeline_software_versions.yml`, where a run now writes
`gene-literature-curation_software_versions.yml`. With `--gene` and no `--outdir` the `--outdir` of these listings is
`<results>/<SYMBOL>`, the run folder of one gene.

## Pipeline overview

- [`<GENE>/`](#a-genes-package) - one folder per gene: the proposal package and the report of a packaged gene, or the
  triage decisions and a note of a gene with nothing to read; both with the gene's [triage record](#the-triage-record)
- [Run summary](#run-summary) - which genes were packaged, finished with nothing to read, or failed, and why
- [Pipeline information](#pipeline-information) - reports Nextflow generates about the run
- [The answer cache](#the-answer-cache) - validated model answers, kept for the next run
- `superseded/<start>/<GENE>/`: created only by a `-resume` that found `<GENE>/` already in `--outdir`: the earlier folder,
  moved aside (see [What `--outdir` already holds](usage.md#what---outdir-already-holds))

Nothing else is published: a gene's intermediate states are inputs of the next task. The triage requests and answers are
published under `<GENE>/triage/` (below); the readers' and the judge's answers are not published as such, and what they
produced travels inside the package's `run/` folder. A gene's package is written only after the run's last model task has
finished (see [When a gene does not finish](usage.md#when-a-gene-does-not-finish)).

### A gene's package

A gene that was packaged (GATA4 here) has these files, 69 in all (the 5 of its triage record included):

<details markdown="1">
<summary>Output files</summary>

- `<GENE>/`
  - `triage/`: the gene's triage record, described [below](#the-triage-record).
  - `proposal/`: the three files the run proposes for the atlas, as they would be after `chd-curator integrate`:
    `curation/literature/<GENE>.yaml` (the gene's literature file), `curation/publications.yaml` and
    `curation/.id_registry.yaml` (the id counter, a hidden file).
  - `run/`: the run folder, curator's record of the run.
    - `texts.json`: the papers the run read and how each text was fetched.
    - `batches.json`, `batches/batch-NN.md`: the reading batches and each batch's manifest, which both readers open.
    - `extract/batch-NN.*`: the first reader's answer for batch NN: `findings.yaml`, `evidence.yaml` (the quotes behind
      them), `papers.json` and `report.md`.
    - `verify/batch-NN.*`: the same four files from the second reader, who is blind to the first.
    - `merge.json`: the ids the first reader's findings were given, and the publications added.
    - `evidence/batch-NN.yaml`: the evidence of each batch under the final finding ids.
    - `comparison.json`: how the two readings compare (agreed, differing, read by one reader only).
    - `judging/judge-NN.md`, `judging/judge-NN.findings.yaml`, `judge/judge-NN.decisions.yaml`: for each batch with a
      finding the readers differ on or that only one of them reported, the judge's manifest, the judge's findings and its
      decisions. A gene whose readers agree on everything has none of these.
    - `assemble.json`: what the judges' findings and the notation rules changed in the literature file.
    - `normalise.json`: the variants `PLACE` normalised (`"variants": []` when no finding names one).
    - `quotes.json`: the check of every quote against its paper.
    - `review.html`: the review page, the same file as `<GENE>/review.html`.
  - `texts/<PMID>/`: what was fetched for each paper the run read. For a real paper that is `abstract.txt`, `fulltext.txt`
    with the raw download in `raw/` when a full text was found, each supplement as text in `supplements/` and as the
    downloaded file in `raw/supplements/`, and `fetch.json` (how and from where it was fetched, its licence, and the failed
    attempts); curator's README ("Gather a run's texts") is the reference. **A package therefore carries the full texts,
    supplements and raw downloads it read**, and sharing a package shares them, under the licence `fetch.json` records for
    each. The synthetic papers of the listings below have an abstract and `fetch.json` and nothing else. Whether a package
    that leaves the site may carry full texts is not decided by this pipeline.
  - `review.html`: the review page for the reviewer named by `--reviewer`.
  - `package.json`: the run id, the atlas commit, the digests of the files the run started from (`base`), and every model
    and its rules that answered (`models`).
  - `base.json`: the same start digests, as `BASE` printed them (the atlas's `HEAD` commit, the digests of the gene's three
    mutable files and of every text folder). `BASE` publishes it for every gene that reached it, so a gene that failed later
    has a folder holding this file alone. A run that is not a `-resume` is refused at start when `<GENE>/` already exists
    (an earlier run's results would sit beside this run's, and `chd-curator integrate` could take the earlier package);
    a `-resume` moves it to `superseded/<start>/<GENE>/` first and deletes nothing, then publishes again (see
    [What `--outdir` already holds](usage.md#what---outdir-already-holds)). `publishDir` replaces a published folder
    (`run/`, `proposal/`, `texts/`) wholesale rather than merging into it (measured on 25.10.4 with a small pipeline).
  - `report.json`, `report.md`: how the run's findings were settled, and what each role cost (answers, cached, failed,
    seconds, tokens, wall seconds).

</details>

`package.json` records the atlas the run started from. `chd-curator integrate` refuses a package whose base no longer matches
the atlas it is given, so a package made from an atlas that has since changed is not integrated by mistake. That holds for a
run that starts from the atlas (`start_at: search`), and for `start_at: batch` only because the pipeline refuses, at start, a
state whose `curation/publications.yaml` and `curation/.id_registry.yaml` differ from `--atlas`'s, or whose literature file
the atlas holds in another form, or any of whose text folders (under `local/literature/texts/`) is not an identical tree to the
atlas's folder of the same name (a whole text folder, or the gene's literature file, that the atlas lacks is accepted; a text folder both hold must match file for file, so an extra file inside it is refused; see [samplesheet input](usage.md#samplesheet-input)). When a run is resumed after the atlas
changed, every task of the gene runs again from `BASE`, and `package.json` carries the new base. **This is why a run is limited to one
gene**: the packages of one run share one base, so once the first is integrated and has changed the shared files (`curation/publications.yaml`, `curation/.id_registry.yaml`)
`chd-curator integrate` refuses the others
(MERGE also numbers every gene's findings from the one counter the run started with, so their ids overlap and the refusal is
what keeps them apart). A samplesheet of more than one gene is therefore refused at start unless `--allow_multi_gene_runs` is
set, and a run that then packages more than one gene warns of this at its end; re-run each remaining gene from the updated
atlas.

The listing for GATA4. The test run has three reading batches (01 to 03) and two judge rows (01, 02) and six papers
(92000001 to 92000006); to keep this short, only batch 01, judge 01 and paper 92000001 are shown, and each other batch,
judge and paper has the same files under its own number:

```text
GATA4/base.json
GATA4/package.json
GATA4/proposal/curation/.id_registry.yaml
GATA4/proposal/curation/literature/GATA4.yaml
GATA4/proposal/curation/publications.yaml
GATA4/report.json
GATA4/report.md
GATA4/review.html
GATA4/run/assemble.json
GATA4/run/batches.json
GATA4/run/batches/batch-01.md
GATA4/run/comparison.json
GATA4/run/evidence/batch-01.yaml
GATA4/run/extract/batch-01.evidence.yaml
GATA4/run/extract/batch-01.findings.yaml
GATA4/run/extract/batch-01.papers.json
GATA4/run/extract/batch-01.report.md
GATA4/run/judge/judge-01.decisions.yaml
GATA4/run/judging/judge-01.findings.yaml
GATA4/run/judging/judge-01.md
GATA4/run/merge.json
GATA4/run/normalise.json
GATA4/run/quotes.json
GATA4/run/review.html
GATA4/run/texts.json
GATA4/run/verify/batch-01.evidence.yaml
GATA4/run/verify/batch-01.findings.yaml
GATA4/run/verify/batch-01.papers.json
GATA4/run/verify/batch-01.report.md
GATA4/texts/92000001/abstract.txt
GATA4/texts/92000001/fetch.json
GATA4/triage/GATA4.triage-check-1.answers.jsonl
GATA4/triage/GATA4.triage-screen.answers.jsonl
GATA4/triage/decisions.round-0.json
GATA4/triage/decisions.round-1.json
GATA4/triage/triage-requests.jsonl
```

### The triage record

`<GENE>/triage/` is what the triage steps produced and no package carries (the package holds only the decisions the proposal
applied). It is published for every gene that reaches triage, whether it is later packaged, finishes with nothing to read or
fails, and a stage that scores the screen against a gold needs exactly these files:

- `triage-requests.jsonl`: one request per pending hit (`SEARCH` found it and the literature file does not decide it yet).
- `<GENE>.triage-screen.answers.jsonl`: the screen's answer to each request, whichever route made it (`ask`, or the
  answers `cluster` fetched). A gene with no pending hit has no screen file.
- `<GENE>.triage-check-1.answers.jsonl`, and `<GENE>.triage-check-2.answers.jsonl` when a follow-up round ran: the check's
  answers, only for the hits the combine step owed it.
- `decisions.round-0.json`, `-1.json` and `-2.json`: what the combine step decided after the screen alone (round 0), after
  the first check (round 1) and after the follow-up (round 2). Each lists the hits still `awaiting_check` and the
  `decisions` made, with the tier that made each. A round exists only if the one before it owed a check, and **the highest
  round that exists is the last one the combine ran, which `TRIAGE_APPLY` read if the gene got that far** (a gene that failed at a check or at apply has the record of the rounds it reached). A shadowed screen decides nothing in round 0.

In the GATA4 run all 18 hits have a screen answer, the check answered 9 of them, and rounds 0 and 1 exist.

The report's per-role wall seconds come from the trace Nextflow writes while the run is live
(`pipeline_info/execution_trace_*.txt`). REPORT passes `chd-curator report` this gene's finished model tasks only
(`bin/gene-trace`). Cached tasks of a resumed run have no wall time of their own (curator's report skips the trace's
`CACHED` rows), so a resumed run's report covers the tasks that ran in that run. With no trace file, or none of the gene's
rows in it (a container that does not see the outdir, or `trace.enabled = false`), the report's wall seconds read `-` and the
task's log says "wall time not measured"; nothing is guessed. The same holds when one of the gene's finished model rows has no value
in `realtime` or `cpus` (Nextflow wrote `-` for a finished task in one CI run, and curator's report refuses such a row): the
whole gene's wall time is then not measured, with the reason in the log, and the gene is still reported. REPORT finds the trace through the environment variable
`CHD_PIPELINE_TRACE` (nextflow.config), which is not part of the task's cache key, so a resume with nothing changed leaves
the report as the first run wrote it.

### A gene with nothing to read

A gene whose triage includes no paper (or whose included papers are all already cited) leaves the run at `BATCH` as
`nothing to read`. It gets no package, no review page and no report. What is published under `<GENE>/` is the triaged state,
a note and the triage record, eleven files for NKX2-5:

<details markdown="1">
<summary>Output files</summary>

- `<GENE>/`
  - `curation/literature/<GENE>.yaml`: the gene's literature file with every hit's triage decision. This is where the owner
    reads them; they reach no `chd-curator integrate`.
  - `curation/publications.yaml`, `curation/.id_registry.yaml`: the publications and the id counter, as the run's state
    held them.
  - `local/literature/runs/<GENE>/<run id>/texts.json`: the run's text record (`"papers": []` here, since no paper was
    included).
  - `triage/`: the triage record, as for a packaged gene (see [above](#the-triage-record)).
  - `nothing-to-read.txt`: a one-line note naming the gene, the run and where the decisions are.
  - `base.json`: the start digests, as for a packaged gene (`null` for the literature file, which did not exist when the
    run started).

</details>

```text
NKX2-5/base.json
NKX2-5/curation/.id_registry.yaml
NKX2-5/curation/literature/NKX2-5.yaml
NKX2-5/curation/publications.yaml
NKX2-5/local/literature/runs/NKX2-5/r1/texts.json
NKX2-5/nothing-to-read.txt
NKX2-5/triage/NKX2-5.triage-check-1.answers.jsonl
NKX2-5/triage/NKX2-5.triage-screen.answers.jsonl
NKX2-5/triage/decisions.round-0.json
NKX2-5/triage/decisions.round-1.json
NKX2-5/triage/triage-requests.jsonl
```

`pipeline_info/genes.tsv` lists the gene as `nothing to read`, process `BATCH`; the log says so at the end of the run, and
the run exits 0. See [When a gene does not finish](usage.md#when-a-gene-does-not-finish). A run in which a gene `failed` exits non-zero instead: see [Exit status](usage.md#exit-status).

### Run summary

<details markdown="1">
<summary>Output files</summary>

- `pipeline_info/`
  - `genes.tsv`: one row per samplesheet gene, with the columns `gene`, `status`, `process`, `kind`, `exit`, `work_dir`.
    `status` is `packaged`, `nothing to read` or `failed`.
    - A `packaged` gene has `-` in the other columns, unless its shadowed triage screen failed and was ignored (exit 1 or
      75): the check then decided every hit, and the gene has a `packaged` row naming `TRIAGE_SCREEN` with its `kind`,
      `exit` and `work_dir` (one row per failed process); the log warns "packaged without their screen's answers".
      A gene is `packaged` once its `PACKAGE` has emitted; a `REPORT` that then fails adds a `packaged` row naming `REPORT`
      (the log warns "packaged, then a task failed").
    - A `nothing to read` gene finished: all of its triaged hits were excluded (or every included paper is already cited),
      so curator's `batch` has no paper to plan, and the gene has no package. Its process is `BATCH`, and its other
      columns are `-`.
    - A `failed` gene has one row per failed process: `kind` follows the exit status, not what caused it: `content` (the process exited 1: the gene was dropped and the
      rest of the run went on; since v0.1.2 a PubMed, VariantValidator or reader/judge `ask` outage exits 75, not 1; a triage-check outage still ends as `TRIAGE_APPLY`'s exit 1, because curator cannot tell it from a refusal there) or `infrastructure` (exit 75, which drops the gene like exit 1: curator's status for an outage, the pipeline's for a cluster or local-server failure, or anything else, which stops the run;
      curator's `merge` and `assemble` exit 2 for a content refusal of one gene, which is recorded here), `exit` the exit status and `work_dir` the task's folder. A gene the run never finished
      (it stopped first) is `failed` with `-` for the process and `infrastructure`.
    - A gene is `packaged` once its `PACKAGE` has emitted, so a stop after that (a `REPORT` that exits 2, say) still lists it
      as `packaged`. The `nothing to read` list is read when the run reaches its end, so a stop before then (one gene's exit
      2, a Ctrl-C) lists as `failed` a gene that had nothing to read, and a gene whose `PACKAGE` had not emitted; a
      `-resume` runs the tasks that did not finish. A run deletes an earlier run's `genes.tsv` and `failed_tasks.tsv` when it
      starts, so any run refused after that, the `--outdir` refusal included, has already deleted them; a run refused because
      a path, or its launch folder, lies inside `--atlas` is refused before the deletion and keeps them. A run that a schema refuses then
      writes no `genes.tsv`. A run refused by the start-up checks after `PREFLIGHT` (the samplesheet rows, the site, `--outdir`)
      writes `genes.tsv` with its header row alone, not one row per samplesheet gene; a refusal by `BASE` writes a failed
      row. A test covers the deletion; the header row is measured, not covered by a test. `--help` deletes nothing.
  - `failed_tasks.tsv`: written only when a task failed: the failures as they happened (gene, process, exit, kind, work
    folder), which `genes.tsv` is made from. It is deleted at the start of each run, before the schemas are checked (the run's `genes.tsv` too).

</details>

The log prints the genes with nothing to read, the packaged genes that share one base (two or more), the genes packaged without their screen's answers or with a task failed after the package, and the failed genes ("genes failed") when the run ends. The GATA4 run's `genes.tsv`
(tab-separated):

```text
gene	status	process	kind	exit	work_dir
GATA4	packaged	-	-	-	-
```

### Pipeline information

<details markdown="1">
<summary>Output files</summary>

- `pipeline_info/`
  - Reports generated by Nextflow, each with the run's date and time in its name: `execution_report_*.html`,
    `execution_timeline_*.html`, `execution_trace_*.txt` and `pipeline_dag_*.html`.
  - `preflight.json`: how the atlas and the site resolved each gene (typed symbol to approved symbol), whether the triage
    screen was shadowed (`shadow`, which each published `decisions.round-N.json` also records) and each role (its backend kind, model and `key_env`), and why the screen's model server did not answer
    (`screen_server_problem`: an error's name or an HTTP status, never the address; `null` when it answered or there was none to ask), written by `PREFLIGHT`.
  - `curator_version.txt`: the line `chd-curator <version>`, the curator `PREFLIGHT` ran when this run or its last resume
    started, written by the workflow once the start-up checks passed. A resume into this `--outdir` under another curator
    is refused first, and so is a resume into an `--outdir` that holds no such file. The record is that of the last run
    whose start-up checks passed in this `--outdir`: when runs of different genes share it, the curator it names need not
    be that of a session resumed by name (read from the code, not measured). On the cluster route the screen runs the cluster's own
    `chd-curator`, whose version no output records.
  - `params_*.json`: the parameters used by the pipeline run.
  - `gene-literature-curation_software_versions.yml`: the pipeline and Nextflow versions.

</details>

Both runs wrote these nine files: the four Nextflow reports, `genes.tsv`, `preflight.json`, `curator_version.txt`, `params_*.json` and
the software versions file (named `literature-pipeline_software_versions.yml` then, `gene-literature-curation_software_versions.yml` now).

[Nextflow](https://docs.seqera.io/platform-cloud/reports/overview) provides excellent functionality for generating various reports relevant to the running and execution of the pipeline. This will allow you to troubleshoot errors with the running of the pipeline, and also provide you with other information such as launch commands, run times and resource usage.

### The answer cache

`answer-cache/<role>/<sha256>.json`: one file per validated model answer, in a folder per role (`triage-screen`,
`triage-check`, `extract`, `blind-read`, `judge`). The GATA4 run wrote 35 (18, 9, 3, 3 and 2 in that order); the NKX2-5
nothing-to-read run wrote 10 (5 `triage-screen`, 5 `triage-check`). It sits beside the results (or at `--answer_cache`) so a
later run can reuse it; it is not part of a package. Runs of different genes can share one `--outdir`, and so this cache; each
gene folder holds one run's outcome. A run on the `cluster` screen route also leaves the task's folder
`<cluster_dir>/<run id>/<gene>/<task hash>/` on the cluster, which nothing removes.
