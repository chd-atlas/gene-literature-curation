# chd-atlas/gene-literature-curation: Changelog

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/)
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## v0.1.0dev - [unreleased<!-- TODO nf-core: replace with date on release -->]

Initial release of chd-atlas/gene-literature-curation, created with the [nf-core](https://nf-co.re/) template.

Renamed from `chd-atlas/literature-pipeline`.

### `Added`

- The whole pipeline: each gene goes from a PubMed search to a proposal package (triage, reading, judging, assembling, a review page, a report). A gene that fails with exit 1 (curator's content failures) or exit 75 (infrastructure: since curator v0.1.2 a PubMed, VariantValidator or reader/judge outage, a cluster or ssh failure, a local server that does not become healthy) is dropped and the run goes on; exit 2 stops the run; `pipeline_info/genes.tsv` lists every gene as packaged, nothing to read or failed (a run deletes an earlier run's `genes.tsv` and `failed_tasks.tsv` when it starts, so a run a schema refuses writes no `genes.tsv`, and one refused by the start-up checks after PREFLIGHT (the rows, the site, `--outdir`) writes the header row alone; a refusal by `BASE` writes a failed row), and its `kind` follows the exit status (exit 1 is `content`, every other status `infrastructure`), not the cause. A gene whose triage leaves no paper to read finishes as `nothing to read` (its triage decisions are published, no package) and does not stop the run.
- The run exits 1 when any samplesheet gene ends `failed`: a last task, `RUN_STATUS`, runs only then, once every gene's path has ended, and fails with `<n> of <m> gene(s) failed: ...` under its own `errorStrategy 'finish'`, so the files still being published are published in full first; `genes.tsv` is written. The run exits 0 when every gene is packaged or has nothing to read.
- The triage screen's three routes (`--screen_route ask|llama|cluster`): the site's own backend, a local server in the llama image, or a Slurm job over ssh.
- `start_at: batch`, from a `state` folder, which is refused at start unless it holds the run folder `--run_id` names and comes from a checkout at the same base as `--atlas` (the same publications file, id registry and text folders; the gene's literature file is absent from the atlas or the same). It works only for a gene the atlas does not hold yet.
- One gene per run: a samplesheet of more than one gene is refused at start unless `--allow_multi_gene_runs` is set, because the packages of one run share one base and `chd-curator integrate` refuses all but the first.
- A run that is not a `-resume` is refused at start when `<outdir>/<GENE>/` already holds an earlier run's results. A `-resume` moves that folder to `<outdir>/superseded/<start>/<GENE>/` before `BASE` and deletes nothing.
- `--cluster_max_hours` (default 24): the longest `CLUSTER_ASK` waits for its job. The task now exits 75 (not 1) for every ssh, rsync, sbatch, `sacct` and job-state failure, except a job that ends `FAILED` with exit code 2 (the job refused its own configuration), which exits 2 and stops the run; `LLAMA_ASK` exits 75 when `serve-and-ask.sh` exits 1 (a server that exits before it is healthy or is not healthy in time, no free port, an `OSError` in `ask`), while a server that dies after it became healthy leaves error rows and a successful task; `CLUSTER_ASK` cancels the job in every such case and during the poll's sleep, and has a time limit of its own.
- `--triage_shadow` takes `auto` (the default) or `always`. (`true` was refused on the command line, where Nextflow reads it as a boolean.)
- The triage record of every gene, published under `<outdir>/<GENE>/triage/`, and `pipeline_info/curator_version.txt`.
- `--reviewer`, required: the name the review page shows.
- `-profile test` runs GATA4 end to end on synthetic data, with no network request from any task.

### `Fixed`

- A run whose `--outdir`, `--answer_cache` or `-work-dir` lies inside `--atlas`, or that is launched from a folder inside it (a link into it included), is refused at start, before the pipeline writes or deletes anything there: the pipeline never writes the atlas (Nextflow's own report, timeline, trace and DAG files still land in such an `--outdir` as the refused run closes, and its `.nextflow.log` and `.nextflow/` in such a launch folder; see docs/usage.md). A `-resume` under a different curator from the one in `pipeline_info/curator_version.txt` is refused at start, before anything is moved, because its cached tasks came from the earlier one, and so is a `-resume` whose `--outdir` holds no such file, which cannot check which curator its cached tasks came from; that file is now written by the workflow after the start-up checks pass, not published by `PREFLIGHT`.
- A cluster or ssh failure, or a local server that does not become healthy, now exits 75: its gene is dropped and the run goes on, recorded as `infrastructure` (it exited 1 and was recorded as `content` before). In shadow, a triage screen that fails (exit 1 or 75) no longer drops its gene: the check decides every hit, `genes.tsv` lists the gene as `packaged` with the failed process, and the log warns. Out of shadow the gene is dropped as before.
- The pipeline's code and config pass Nextflow's strict syntax (`nextflow lint .`: 0 errors, 0 warnings on 25.10.4 and on 26.10.7), and the config parses on 26.10.7, which it did not before. Behaviour is unchanged: the tests were measured on 25.10.4.
- The pipeline pins curator v0.1.3 as one commit (`params.curator_commit`, the one pin for the native-test action and the conda environment) and as two image digests, and `-profile conda` installs that curator from the pin (`assets/curator-environment.yml`). The `--screen_route llama` route is refused at start under `-profile conda` or `mamba`: it needs the `curator-llama` image.
- The pipeline pins curator v0.1.3 (native environment and container images; see the next entry). Since curator v0.1.2 a PubMed or VariantValidator outage, and a reader or judge `ask` run without `--allow-errors` whose every failed request was a transient error, now exit 75 and are recorded `infrastructure` (they exited 1 and read `content` before); a triage-check outage still ends as `TRIAGE_APPLY`'s exit 1, because curator cannot tell it from a refusal there.
- A gene is `packaged` in `genes.tsv` once its `PACKAGE` has emitted, so a stop or a failed `REPORT` after that no longer lists it `failed`; a `REPORT` that fails then adds a `packaged` row naming `REPORT`, the log warns "packaged, then a task failed", and the run still exits 1. The end-of-run log lists each failed gene once, with its failed processes, under the heading `genes failed:`.
- `CLUSTER_ASK` waits for its job at most `cluster_max_hours`, or the task's time limit less ten minutes when a `process.resourceLimits` time caps it lower, and exits 2 when that is zero or less (a capped wait counts from the start of the task, and in every wait the poll sleeps at most what is left of it); its rsync copies pass `-s`, so a space in `cluster_dir` reaches the cluster as one path.
- `--show_hidden` given alone now runs the pipeline's start-up checks like any other run (it skipped the atlas check and the deletion before).
- A samplesheet with a `fields` column, or any other column the schema does not declare, is refused. A link into `--atlas` that dangles, or points back into it, is refused, and the refusal prints the resolved path; two links that point into each other no longer overflow the stack.
- An empty or unreadable `pipeline_info/curator_version.txt` refuses a `-resume`, as a different curator does.
- `bin/curator-python` finds the interpreter of a `chd-curator` launcher whose shebang names no python (pip's long-path launcher, a link to a launcher).
- A finished model task whose trace row has no `realtime` or `cpus` value (Nextflow wrote `-` in one CI run) no longer stops the run: `bin/gene-trace` exits 4 and REPORT records "wall time not measured" with the reason, instead of curator's report failing with exit 2.

### `Dependencies`

### `Deprecated`
