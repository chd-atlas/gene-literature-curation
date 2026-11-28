# chd-atlas/literature-pipeline: Output

## Introduction

This document describes what a run writes to `--outdir`. All paths are relative to it. The listings below are real: they
are `find <outdir> -type f | sort` after two native runs on the synthetic data of `tests/data/e2e`, with curator v0.1.1 and
the atlas pinned in `tests/data/e2e/atlas-commit`:

- `nextflow run . -profile test --reviewer <name> --outdir <outdir>` (GATA4, a packaged gene);
- the same with `--input <a sheet naming NKX2-5> --site_config tests/data/e2e/site/nothing.NKX2-5.yaml`, the way
  `tests/pipeline.nf.test`'s nothing-to-read test runs it (NKX2-5, a gene with nothing to read).

Nothing is listed that those runs did not write, and nothing they wrote is left out, except that a run writes
`pipeline_info/failed_tasks.tsv` only when a task failed (neither run had a failure).

## Pipeline overview

- [`<GENE>/`](#a-genes-package) - one folder per gene: the proposal package and the report of a packaged gene, or the
  triage decisions and a note of a gene with nothing to read
- [Run summary](#run-summary) - which genes were packaged, finished with nothing to read, or failed, and why
- [Pipeline information](#pipeline-information) - reports Nextflow generates about the run
- [The answer cache](#the-answer-cache) - validated model answers, kept for the next run

Nothing else is published: a gene's intermediate states, the requests it sent and the answers it got are inputs of the next
task, and the answers also travel inside the package's `run/` folder.

### A gene's package

A gene that was packaged (GATA4 here) has these files, 64 in all:

<details markdown="1">
<summary>Output files</summary>

- `<GENE>/`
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
      differing finding, the judge's manifest, the judge's findings and its decisions. A gene whose readers agree on
      everything has none of these.
    - `assemble.json`: what the judges' findings and the notation rules changed in the literature file.
    - `normalise.json`: the variants `PLACE` normalised (`"variants": []` when no finding names one).
    - `quotes.json`: the check of every quote against its paper.
    - `review.html`: the review page, the same file as `<GENE>/review.html`.
  - `texts/<PMID>/`: the text of each paper the run read, as `abstract.txt` and `fetch.json` (how and from where it was
    fetched, its licence, and the failed attempts). The synthetic papers have an abstract and nothing else.
  - `review.html`: the review page for the reviewer named by `--reviewer`.
  - `package.json`: the run id, the atlas commit, the digests of the files the run started from (`base`), and every model
    and its rules that answered (`models`).
  - `base.json`: the same start digests, as `BASE` printed them.
  - `report.json`, `report.md`: how the run's findings were settled, and what each role cost (answers, cached, failed,
    seconds, tokens, wall seconds).

</details>

`package.json` records the atlas the run started from. `chd-curator integrate` refuses a package whose base no longer matches
the atlas, so a package made before the atlas changed is not integrated by mistake. When a run is resumed after the atlas
changed, every task of the gene runs again from `BASE`, and `package.json` carries the new base.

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
```

The report's per-role wall seconds come from the trace Nextflow writes while the run is live
(`pipeline_info/execution_trace_*.txt`). REPORT passes `chd-curator report` this gene's finished model tasks only
(`bin/gene-trace`). Cached tasks of a resumed run have no wall time of their own (curator's report skips the trace's
`CACHED` rows), so a resumed run's report covers the tasks that ran in that run. With no trace file, or none of the gene's
rows in it (a container that does not see the outdir, or `trace.enabled = false`), the report's wall seconds read `-` and the
task's log says "wall time not measured"; nothing is guessed. REPORT finds the trace through the environment variable
`CHD_PIPELINE_TRACE` (nextflow.config), which is not part of the task's cache key, so a resume with nothing changed leaves
the report as the first run wrote it.

### A gene with nothing to read

A gene whose triage includes no paper (or whose included papers are all already cited) leaves the run at `BATCH` as
`nothing to read`. It gets no package, no review page and no report. What is published under `<GENE>/` is the triaged state
and a note, six files for NKX2-5:

<details markdown="1">
<summary>Output files</summary>

- `<GENE>/`
  - `curation/literature/<GENE>.yaml`: the gene's literature file with every hit's triage decision. This is where the owner
    reads them; they reach no `chd-curator integrate`.
  - `curation/publications.yaml`, `curation/.id_registry.yaml`: the publications and the id counter, as the run's state
    held them.
  - `local/literature/runs/<GENE>/<run id>/texts.json`: the run's text record (`"papers": []` here, since no paper was
    included).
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
```

`pipeline_info/genes.tsv` lists the gene as `nothing to read`, process `BATCH`; the log says so at the end of the run, and
the run exits 0. See [When a gene does not finish](usage.md#when-a-gene-does-not-finish).

### Run summary

<details markdown="1">
<summary>Output files</summary>

- `pipeline_info/`
  - `genes.tsv`: one row per samplesheet gene, with the columns `gene`, `status`, `process`, `kind`, `exit`, `work_dir`.
    `status` is `packaged`, `nothing to read` or `failed`.
    - A `packaged` gene has `-` in the other columns. A gene is `packaged` once its `REPORT` has finished.
    - A `nothing to read` gene finished: all of its triaged hits were excluded (or every included paper is already cited),
      so curator's `batch` has no paper to plan, and the gene has no package. Its process is `BATCH`, and its other
      columns are `-`.
    - A `failed` gene has one row per failed process: `kind` is `content` (the process exited 1: the gene's own content,
      the rest of the run went on; every exit 1 is classed this way, whatever caused it) or `infrastructure` (anything
      else, which stops the run), `exit` the exit status and `work_dir` the task's folder. A gene the run never finished
      (it stopped first) is `failed` with `-` for the process and `infrastructure`.
    - A run that stopped during `PACKAGE` or `REPORT` can list as `failed` a gene whose package was already published,
      because `packaged` waits for `REPORT`; a `-resume` runs the tasks that did not finish (not covered by a test).
  - `failed_tasks.tsv`: written only when a task failed: the failures as they happened (gene, process, exit, kind, work
    folder), which `genes.tsv` is made from. It is deleted at the start of each run.

</details>

The log prints the genes with nothing to read and the failed genes when the run ends. The GATA4 run's `genes.tsv`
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
  - `preflight.json`: how the atlas and the site resolved each gene (typed symbol to approved symbol) and each role (its
    backend kind, model and `key_env`), written by `PREFLIGHT`.
  - `params_*.json`: the parameters used by the pipeline run.
  - `literature-pipeline_software_versions.yml`: the pipeline and Nextflow versions.

</details>

Both runs wrote these eight files: the four Nextflow reports, `genes.tsv`, `preflight.json`, `params_*.json` and
`literature-pipeline_software_versions.yml`.

[Nextflow](https://docs.seqera.io/platform-cloud/reports/overview) provides excellent functionality for generating various reports relevant to the running and execution of the pipeline. This will allow you to troubleshoot errors with the running of the pipeline, and also provide you with other information such as launch commands, run times and resource usage.

### The answer cache

`answer-cache/<role>/<sha256>.json`: one file per validated model answer, in a folder per role (`triage-screen`,
`triage-check`, `extract`, `blind-read`, `judge`). The GATA4 run wrote 35 (18, 9, 3, 3 and 2 in that order); the NKX2-5
nothing-to-read run wrote 10 (5 `triage-screen`, 5 `triage-check`). It sits beside the results (or at `--answer_cache`) so a
later run can reuse it; it is not part of a package.
