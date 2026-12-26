# chd-atlas/gene-literature-curation: Usage

> _The pipeline's parameters are defined by its schema (`nextflow_schema.json`), which is authoritative; the tables below
> list the ones a run uses, in groups of their own, and leave out the schema's `--trace_report_suffix` and
> `--pipelines_testdata_base_path`._

## Introduction

The pipeline takes each gene of a samplesheet from a PubMed search to a **proposal package**: the gene's literature file
as the pipeline would write it, the run's evidence, the texts it read, a review page and a report. It writes nothing to
the atlas: the package is integrated with `chd-curator integrate`, then reviewed and applied there with the atlas's own
commands. The README has the flow diagram and the step table.

**What passes start-up today, for a site with real models, is a native run under the local executor.** Curator v0.1.6.13's
register holds no `pass` entry for any role; for the four capable roles it holds only `reference` entries, all for
`claude_code` models, and the pipeline refuses a `claude_code` role under a container engine or a non-local executor
(below). Every container and scheduler command on this page is therefore for a site whose capable roles hold `pass`
entries, and none does today. What has run: the [test profile](#the-test-profile) on synthetic data, natively and in containers (see [Container profiles](#container-profiles)); a replay of a real gene from its recorded answers (below, under [Samplesheet input](#samplesheet-input)); and cluster jobs in which a CPU model answered the shadowed triage screen, for the test profile and for two real genes (under [Local models](#local-models)). Capable roles have answered on live models only in trial runs of two genes. TBX20 reached a package on 2026-12-04, in a run started at `batch` from an earlier run's state, with the live models' answers taken from the answer cache; NKX2-6, with 13 papers, went from the search to a package in one run on 2026-12-26 (18 minutes, curator v0.1.6.13): the screen ran on the cluster, and the readers and the judge each had their first answer accepted; the check's 13 answers came from the answer cache of a trial earlier that day, which had stopped at `EXTRACT`. No larger gene has done that in one run.

What a run needs, in the order this page covers it:

1. [a samplesheet](#samplesheet-input);
2. [a site file](#the-site-file), written once with `chd-curator site-init`, whose roles name a backend for each of the five
   model roles ([the site config](#the-site-config-and-its-backends)); it also gives the reviewer, the atlas and the results
   folder;
3. [a Nextflow secret](#keys-and-secrets) for the key that config names, if it names one;
4. an atlas checkout (`--atlas`, only read) and a reviewer name (`--reviewer`), both from the site file unless you give them;
5. [an engine and a scheduler](#container-profiles): none for a native run (`-profile conda` builds the curator environment,
   which is not a container engine), `singularity` or `apptainer` for a container run.

## Samplesheet input

One row per gene, comma-separated, with a header row (`assets/schema_input.json` is the definition). `--gene <SYMBOL>` is the
same as a samplesheet with that one row (the pipeline writes it and reads it through the same schema, so the symbol rule below
applies to it too). **One gene per run:** a
sheet that lists more than one gene is refused at start (the run stops before any gene work; no exit status is promised or tested), saying how many it lists, that the
packages of one run share one base so that, once the first is integrated and has changed the shared files (`curation/publications.yaml`, `curation/.id_registry.yaml`), `chd-curator integrate` refuses the others, and
that each gene should be run separately. `--allow_multi_gene_runs` lifts the refusal; the run then goes ahead and, if it
packages more than one gene, ends with a warning saying the same.

```csv title="samplesheet.csv"
gene
GATA4
```

The samplesheet takes only the columns in this table: any other column is refused at start with nf-schema's "Error for field '<column>' (<value>): False schema always fails" (measured 2026-12-01 on 25.10.4 with a `notes` column: `Entry 1: Error for field 'notes' (x): False schema always fails`).

| Column        | Required               | Rule                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                             |
| ------------- | ---------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `gene`        | yes                    | The gene symbol as typed (approved, alias or previous): letters, digits, `.`, `_` and `-`, starting with a letter or digit. The run is refused at start if the atlas does not resolve it, if the gene is not published in the atlas, or if two rows name one gene.                                                                                                                                                                                                                                                               |
| `mode`        | no                     | `new` (the default and the only value). `backfill` is refused: curator's `assemble` needs `--verifier` for a backfill (its blind pass records no `extracted_by`) and the pipeline has no source for that name. `reread` is refused: curator's `batch` does not plan a reread yet.                                                                                                                                                                                                                                                |
| `start_at`    | no                     | `search` (the default) or `batch`. `batch` starts at the reading batches, from a `state` folder. `judge` is not available: fix rounds are not part of this pipeline.                                                                                                                                                                                                                                                                                                                                                             |
| `state`       | with `start_at: batch` | An existing folder that `chd-curator export-state` wrote. Allowed only with `start_at: batch`. It is checked at start (the run stops before any gene work, naming the row and what differs): it holds exactly one gene folder under `local/literature/runs`, for this gene, and that folder holds the run folder named by `--run_id`; and it comes from a checkout at the same base as `--atlas` (next paragraph).                                                                                                               |
| `study_types` | no                     | `PMID:<n>=<StudyType>`, several joined by `;`: the study type of a paper the readers left without one. A reader leaves it null when no type fits the paper's design (curator's extract rules: ask the curator), and `MERGE` then stops the gene, naming the paper; this column gives `MERGE` the curator's answer, as `chd-curator merge --study-type`. `MERGE` refuses an entry for a paper its reader typed or that needs no new Publication, and a type the atlas does not list. With `--gene`, pass `--study_types` instead. |

**Start-up refusals the table does not name.** The run is also refused at start for: an empty samplesheet (it needs at least one
gene); an `--input` path that does not match `^\S+\.csv$` (no space, ending in `.csv`); a Nextflow secrets store that cannot be
read; a model-process executor the check cannot decide (see [A gateway example](#a-gateway-example), where the placement refusal is described), and
Nextflow's own refusal of a dynamic executor. At launch, a warning (not a refusal) says "could not read the atlas HEAD with
git" when the launch host cannot read the atlas's commit; `base.json` then carries a null commit unless the curator image has git.

**Why a state must have the atlas's base, and what that allows.** Every scratch root of a `start_at: batch` gene takes the state's
literature file, `curation/publications.yaml` and `curation/.id_registry.yaml` in place of the atlas's, while the package records
the atlas's base, which is what `chd-curator integrate` compares. A state from an older or newer checkout would therefore pass
integrate's base check and replace the atlas's newer approvals, registry counter and publications with its own copies
(reported by the replay of a real gene made before this check existed: the proposal dropped the 8 approvals a newer atlas
held; not re-measured here). So the start-up check requires `curation/publications.yaml` and `curation/.id_registry.yaml` to
be byte-identical to `--atlas`'s, the gene's literature file to be absent from the atlas or byte-identical to the state's, and
each text folder under the state's `local/literature/texts/` to be absent from the atlas or an identical tree (the same files,
byte for byte; symbolic links are followed and mtimes ignored), because curator's base digests every text folder; each file or
folder that is not is named. **Because `SEARCH` always rewrites the gene's literature file, a `start_at: batch` run works
only for a gene the atlas does not hold yet.** A state for any other gene carries a rewritten file that differs from the atlas's
and is refused; start that gene from `search`, until curator records a state's base (a planned curator change). The run id is
`--run_id`, or `nf-` plus 12 hex digits of the session id when it is not given, so a state needs `--run_id` naming its own run
folder.

**The replay of a real gene.** Measured once (2026-11-28), before the start-up state check existed. Phase 2's MMP21
acceptance run was replayed with `start_at: batch` from its pre-run state. The readers' and judge's recorded answers stood in
for the models, split by paper into the pipeline's six batches (the acceptance read two hand-made ones); placement and PubMed
ran live. The run exited 0 with a package. `assemble.json`, `normalise.json`, the publications file and the id registry were
byte-identical to the acceptance's, the comparison held the same 8 findings, and 12 of 12 variants were placed at the same
coordinates. `chd-curator integrate` onto a scratch copy of the atlas, then `chd-atlas validate`, gave 0 errors. Today's state
check refuses a state for a gene the atlas holds, so this replay could not be repeated as it was.

An [example samplesheet](../assets/samplesheet.csv) has been provided with the pipeline.

## The site file

One private YAML holds a person's setup: who reviews, where the atlas and the results are, which model fills each role and,
for a cluster, how to reach it. `chd-curator site-init` writes it and `chd-curator check-setup` checks it. Curator's README
([Site config](https://github.com/chd-atlas/curator/blob/v0.1.6.13/README.md#site-config)) defines the roles (`use: ENTRY` from
its register, or a full backend), the other sections and every check, and is not repeated here.

The pipeline reads the file at `--site_config`, else at `$CHD_CURATOR_SITE` (set empty, it means no file), else at
`~/.config/chd-curator/site.yaml` when that exists, the order `chd-curator` uses. These values become the defaults of the
parameters beside them, and a flag or `-params-file` value wins over each:

| Site file              | Parameter                | Notes                                                                                                                                             |
| ---------------------- | ------------------------ | ------------------------------------------------------------------------------------------------------------------------------------------------- |
| `reviewer`             | `--reviewer`             | the name the review page shows                                                                                                                    |
| `atlas`                | `--atlas`                | a leading `~/` is your home                                                                                                                       |
| `results`              | `--outdir`               | a leading `~/` is your home; with `--gene`, `--outdir` is `<results>/<SYMBOL>` (a run folder per gene), and each gene lands in `<outdir>/<GENE>/` |
| `cluster:` (present)   | `--screen_route`         | `cluster` when the file has a `cluster:` section, else `ask`; a flag wins                                                                         |
| `cluster.host`         | `--cluster_host`         | the cluster section's values are used only by the cluster route                                                                                   |
| `cluster.folder`       | `--cluster_dir`          |                                                                                                                                                   |
| `cluster.partition`    | `--cluster_partition`    |                                                                                                                                                   |
| `cluster.memory`       | `--cluster_memory`       |                                                                                                                                                   |
| `cluster.max_hours`    | `--cluster_job_hours`    |                                                                                                                                                   |
| `cluster.llama_server` | `--cluster_llama_server` |                                                                                                                                                   |
| `cluster.model_file`   | `--cluster_model_file`   |                                                                                                                                                   |
| `cluster.modules`      | `--cluster_modules`      | a list is joined with spaces; a string is passed on unchanged for curator to judge                                                                |

The parameter reads a scalar as text (`memory: 200` is "200"), but curator's loader, which `PREFLIGHT` runs, refuses a number
there: quote it (`memory: "200G"`; `site-init` quotes every string). A file that is not valid YAML, is not a mapping, or has a
section of the wrong shape is refused at start, naming the file and `chd-curator check-setup --site <that file>`, which says what is
wrong with it. A `--site_config` that names no file, or one that cannot be read, is refused as such ("does not exist or cannot be read"), and a
`$CHD_CURATOR_SITE` that names a missing file is refused naming the variable. With no site file and no `--site_config` the run is
refused, naming `chd-curator site-init`. The roles are read by
`PREFLIGHT` ([below](#the-site-config-and-its-backends)).

## The site config and its backends

`--site_config` is the YAML that maps each of the five model roles to a backend (its `roles:` section; the rest of the file is described above). Keep it outside every repository and
never commit it: it holds no key, only `key_env`, the name of the environment variable a key arrives in. Curator's loader
refuses the common shapes of a pasted secret, but cannot prove a file holds none. The roles, in run order, are
`triage-screen`, `triage-check`, `extract`, `blind-read` and `judge`; `extract` and `blind-read` must be different models.

Every fact in this table comes from curator's README and `chd-curator ask --help` at v0.1.2 (the `ask --help` exit codes and options were re-read at v0.1.3 and are unchanged for what the rows below state):

| Backend `kind`   | What it is                                                                                                       | Secret                                                                                                                                           | Needs a register entry?                                                                                      |
| ---------------- | ---------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------ | ------------------------------------------------------------------------------------------------------------ |
| `openai_compat`  | a server speaking the OpenAI chat API: a local `llama-server`, or a gateway. `settings.base_url` is where it is. | `key_env` is optional in curator; if set, that variable must be set and non-empty. In this pipeline it must be `ANTHROPIC_API_KEY` or `LLM_KEY`. | Yes: `pass` or `reference` for that role                                                                     |
| `anthropic`      | the Anthropic Messages API                                                                                       | `key_env` is required                                                                                                                            | Yes: `pass` or `reference` for that role; curator's `reference` entries are all `claude_code` today          |
| `claude_code`    | the Claude Code executable                                                                                       | none: the pipeline gives the process no secret                                                                                                   | Yes, like the others: the register lists `reference` entries for the `claude-*` models of the roles it names |
| `replay`, `fake` | recorded files, or answers scripted in the site config (what the tests use)                                      | none                                                                                                                                             | No                                                                                                           |

Curator says: "A model may fill a role only if
`src/chd_curator/workflow/qualification.yaml` records it as `pass` or `reference` for that role; `fail` and absent are
refused." The register is keyed on the backend's kind,
its model and a hash of every setting that is not transport (`base_url`, `timeout_seconds`, `dir`), so a changed setting
is a different, unqualified model. A model the register does not qualify for a role is refused (exit 2) before any call.
**The one exception is `triage-screen`, which may run shadowed** (`chd-curator check-site --shadow-role triage-screen`,
`ask --shadow`): in shadow the check decides every hit. `--triage_shadow auto` (the default) shadows the screen only when
its model is not qualified; `--triage_shadow always` always does. No other role may be shadowed.

The pipeline reads the site at start, in `PREFLIGHT`, with curator's own loader: a role the register refuses stops the run
before any gene is worked on, and so does a `key_env` other than the two names in the next section.

The triage screen is the one role a local model fills today; its two routes (`--screen_route ask|cluster`; the default
is `cluster` when the site file has a `cluster:` section and `ask` otherwise) are described under [Local models](#local-models).
On route `ask` a `triage-screen` role that is an `openai_compat` entry with no `settings.base_url` is refused at start (exit 2),
because nothing answers it and the run would stop at `TRIAGE_SCREEN` after the search; the message names the fixes (a
`cluster:` section in the site file, or `--screen_route cluster`; or a `base_url` of a server you run).
Every screen entry in curator v0.1.6.13's register is such an entry, and `site-init` writes no `base_url`.

## Keys and secrets

The pipeline supports exactly two secret names, `ANTHROPIC_API_KEY` and `LLM_KEY`, and a site's `key_env` must be one of
them (any other is refused at start, before a secret is looked up). Define the one you use as a Nextflow secret, not in a
file, a parameter or the environment (the command below leaves the value in your shell history, Nextflow keeps the store as the file
`$NXF_HOME/secrets/store.json`, and how a secret reaches a task was measured under the local executor only):

```bash
nextflow secrets set ANTHROPIC_API_KEY <value>
nextflow secrets set LLM_KEY <value>
```

A secret reaches only the processes that need it. `conf/modules.config` gives each of the five model processes
(`TRIAGE_SCREEN`, `TRIAGE_CHECK`, `EXTRACT`, `BLIND_READ`, `JUDGE`) the one key _its own role's backend_ names, and gives no
other process a `secret` directive: not `PREFLIGHT`, not the code processes. `CLUSTER_ASK` runs under the
name `TRIAGE_SCREEN`, so the selector reaches it too and it receives the screen role's key when that role names one. A role mapped
to `claude_code` is given none. A key exported in the shell that launches Nextflow reaches every local task, and no code process unsets
`ANTHROPIC_API_KEY` or `LLM_KEY` (read from the modules, not measured), so keep keys out of the environment. The NCBI key is
the opposite case: every task that reaches PubMed runs without one (`bin/in-scratch-root --network` unsets `NCBI_API_KEY`), so a
site's NCBI key is ignored. The run is refused before any gene is worked on when a key a role names is not a defined
secret.

## Running the pipeline

The typical command for running the pipeline is as follows. It is for a site whose capable roles hold `pass` entries, which none
does today (see the top of this page), and it was not run (no release to give to `-r`, and only the test profile has run in containers, see [Container profiles](#container-profiles)):

```bash
nextflow run chd-atlas/gene-literature-curation -r <release> -profile singularity \
   --input samplesheet.csv --atlas <atlas checkout> --site_config site.yaml \
   --reviewer "<name>" --outdir <OUTDIR>
```

With a site file, the one command is `nextflow run chd-atlas/gene-literature-curation -r dev -profile conda --gene <SYMBOL>`
(the README's Quick start); the run folder is then `<results>/<SYMBOL>/`.

Note that the pipeline will create the following files in your working directory:

```bash
work                # Directory containing the nextflow working files
<OUTDIR>            # Finished results in specified location (defined with --outdir)
.nextflow.log       # Log file from Nextflow
# Other nextflow hidden files, eg. history of pipeline runs and old logs.
```

If you wish to repeatedly use the same parameters for multiple runs, rather than specifying each flag in the command, you
can specify these in a params file: `-params-file <file>`, in `yaml` or `json`.

> [!WARNING]
> Do not use `-c <file>` to specify parameters as this will result in errors. Custom config files specified with `-c` must only be used for [tuning process resource specifications](https://nf-co.re/docs/running/run-pipelines#configuring-pipelines), other infrastructural tweaks (such as output directories), or module arguments (args).

```yaml title="params.yaml"
input: "./samplesheet.csv"
atlas: "<atlas checkout>"
site_config: "<site.yaml>"
reviewer: "<name>"
outdir: "./results/"
```

### Updating the pipeline

When you run the above command, Nextflow automatically pulls the pipeline code from GitHub and stores it as a cached version. When running the pipeline after this, it will always use the cached version if available - even if the pipeline has been updated since. To make sure that you're running the latest version of the pipeline, make sure that you regularly update the cached version of the pipeline:

```bash
nextflow pull chd-atlas/gene-literature-curation
```

### Reproducibility

Specify the pipeline version with `-r` (one hyphen), for example `-r <release>`, so that a specific version of the pipeline
code is used. The [releases page](https://github.com/chd-atlas/gene-literature-curation/releases) lists the versions. Do not put
cluster-specific paths or institutional profiles in a parameter file you share.

## Parameters a run needs

`--gene <SYMBOL>` or `--input <samplesheet>` (exactly one) has no default. `--outdir`, `--atlas` and `--reviewer` are
required, and each takes its default from [the site file](#the-site-file) when you do not give it; `--site_config` is that file
itself (`$CHD_CURATOR_SITE`, else the default path, when it exists). A run
with no value for one of them, because there is no site file and no flag, is refused at start, naming `chd-curator site-init`
(or, for `--outdir`, `--outdir` itself: a `--input` run has no gene to name its folder after, and a `--gene` run needs the
file's `results`). The site file's `results` is the folder of all your runs, and with `--gene` the run's `--outdir` is
`<results>/<SYMBOL>`: every run deletes `<outdir>/pipeline_info/genes.tsv` and `failed_tasks.tsv` and rewrites `curator_version.txt`, so one folder shared by two genes would lose the
first's records. A flag or `-params-file` value always wins.
`--atlas` is an atlas checkout; it is
only read, made absolute once at launch, and bound read-only into containers. The pipeline never writes it: a run whose
`--outdir`, `--answer_cache` (when given) or `-work-dir` lies inside it, or that is launched from a folder inside it, a
symbolic link into it included, is refused first thing, before the pipeline writes or deletes anything (the earlier run's
`genes.tsv` and `failed_tasks.tsv` in `--outdir` stay as they were, and the answer cache is not created).
Nextflow itself still writes into such an `--outdir` as the refused run closes, after the refusal, at the paths
`nextflow.config` gives under it: `<outdir>/pipeline_info/` with the execution report, timeline, trace and DAG
(`execution_report_*.html`, `execution_timeline_*.html`, `execution_trace_*.txt`, `pipeline_dag_*.html`; measured on
25.10.4 with `nextflow run`, where under nf-test the trace goes to nf-test's own file). For such a `-work-dir` it leaves an
empty `work` folder (measured on 25.10.4). Remove them yourself.
Nextflow itself also writes `.nextflow.log` and `.nextflow/` (its history and task cache) into the launch folder, so
launch from a folder outside the atlas: a run launched from inside it is refused by the pipeline's first check, and still
leaves those two there (measured on 25.10.4: `.nextflow/` held `cache`, `history` and `plr`). The atlas's CLI is
`<atlas>/.venv/bin/chd-atlas` unless the environment variable `CHD_ATLAS_CLI` names another, and the atlas's Python code
runs from `<atlas>/src`. `--reviewer` is required; its default is the site file's `reviewer`, and with neither the run is refused: the page names who reviews it, never a guess. A name with no letter a-z and no digit is refused too, because curator names the review files after it. Give parameters on the
command line or in a `-params-file`, never in a `-c` config file.

### Input/output options

| Parameter                 | Default                                                                                                       | Description                                                                                                                                                                                                                                                                                                                  |
| ------------------------- | ------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `--gene`                  | none                                                                                                          | One gene symbol, the same as a samplesheet with that one row. Exactly one of `--gene` and `--input` is required.                                                                                                                                                                                                             |
| `--study_types`           | none                                                                                                          | With `--gene`: the study types `MERGE` cannot take from the readers, as the samplesheet's `study_types` column gives them (`PMID:<n>=<StudyType>`, several joined by `;`). Refused with `--input`.                                                                                                                           |
| `--input`                 | none: give this or `--gene`                                                                                   | Path to the comma-separated samplesheet: one row per gene.                                                                                                                                                                                                                                                                   |
| `--outdir`                | with `--gene`: the site file's `results` + `/<SYMBOL>`; with `--input`: none, give it                         | The output directory. A local directory only: see [Failure records and `--outdir`](#failure-records-and---outdir).                                                                                                                                                                                                           |
| `--atlas`                 | the site file's `atlas`                                                                                       | The atlas checkout the pipeline reads (never written). Its code runs from here.                                                                                                                                                                                                                                              |
| `--site_config`           | `$CHD_CURATOR_SITE`, else `~/.config/chd-curator/site.yaml`, when that file exists (the site file's own path) | The site config YAML that maps each model role to a backend.                                                                                                                                                                                                                                                                 |
| `--reviewer`              | the site file's `reviewer`                                                                                    | The name the review page shows as its reviewer; it needs a letter a-z or a digit.                                                                                                                                                                                                                                            |
| `--answer_cache`          | `<outdir>/answer-cache`                                                                                       | A directory of validated model answers, reused across runs.                                                                                                                                                                                                                                                                  |
| `--max_model_tasks`       | 4                                                                                                             | `maxForks` of each model process: `TRIAGE_SCREEN`, `TRIAGE_CHECK` (twice: its first round and its follow-up are two processes), `EXTRACT`, `BLIND_READ`, `JUDGE`, and `CLUSTER_ASK` when used. Up to that many tasks of each run at once, so up to six times that many model tasks in all: a limit per process, not per run. |
| `--run_id`                | `nf-` plus the first 12 hex digits of the Nextflow session id                                                 | The run id, one path component; `-resume` keeps the session id. A `start_at: batch` row needs the run id of its state's run folder.                                                                                                                                                                                          |
| `--triage_shadow`         | `auto`                                                                                                        | `auto`: run the triage screen in shadow only when its model is not qualified; `always`: always shadow.                                                                                                                                                                                                                       |
| `--screen_route`          | `cluster` when the site file has a `cluster:` section, else `ask`                                             | Where the triage screen runs: `ask` (the site's own backend, a local server you run included) or `cluster` (a job over ssh).                                                                                                                                                                                                 |
| `--allow_multi_gene_runs` | `false`                                                                                                       | Allow a samplesheet of more than one gene (see [Samplesheet input](#samplesheet-input)).                                                                                                                                                                                                                                     |
| `--run_on`                | today                                                                                                         | The date the search records, `YYYY-MM-DD`.                                                                                                                                                                                                                                                                                   |
| `--batch_budget_kb`       | curator's own default                                                                                         | The text budget per reading batch, in kilobytes.                                                                                                                                                                                                                                                                             |
| `--http_cassette`         | none                                                                                                          | Hidden, tests only: a folder of recorded HTTP answers curator replays instead of reaching the network.                                                                                                                                                                                                                       |

### Container options (hidden)

| Parameter             | Default                                             | Description                                                                                                                                                                                                                                                                                                                                      |
| --------------------- | --------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| `--curator_commit`    | `5c6b3ef6…24da0d`                                   | The commit of curator's v0.1.6.13 tag: the one pin `-profile conda` installs curator from. Not to be set: it also sets the git ref of the install command CLUSTER_ASK prints, and the conda environment carries its own copy of the sha, so a different value moves the cluster curator's path and that command's ref, and changes nothing else. |
| `--curator_container` | `ghcr.io/chd-atlas/curator@sha256:7a5e02a0…731e04a` | The curator image every process but `CLUSTER_ASK` and `RUN_STATUS` runs in, pinned by digest (curator v0.1.6.13).                                                                                                                                                                                                                                |

### Local model options (hidden)

The `--cluster_*` parameters; see [Local models](#local-models) for each.

### Institutional config and generic options (hidden, except three)

The nf-core template's parameters: `--custom_config_version`, `--custom_config_base`, `--config_profile_*`,
`--publish_dir_mode` (default `copy`), `--monochrome_logs`, `--validate_params`, `--version`, `--help`, `--help_full` and
`--show_hidden` (the last three are the ones the schema does not hide; measured on 25.10.4: `--help` prints exactly these three
under "Generic options", and `--allow_multi_gene_runs` under "Input/output options", where the table above lists it).

## The test profile

`-profile test` runs GATA4 from search to a package with no model and no network request from any task: HTTP is answered from the recorded
cassette in `tests/data/e2e/cassette`, every model role runs on the scripted fake backend of
`tests/data/e2e/site/shadow.GATA4.yaml`, and the atlas is the checkout given with `--atlas`
(at the commit `tests/data/e2e/atlas-commit` pins). The data is synthetic. `chd-curator` must be on the `PATH`.

```bash
nextflow run . -profile test --atlas <atlas> --reviewer <name> --outdir <OUTDIR>
```

The profile takes no value from your own site file (the file is still parsed, and nothing it holds reaches the run): it sets the atlas, the reviewer, the results folder, the screen route and every `cluster_*`
value back to nothing (`conf/test.config`), so `--atlas`, `--reviewer` and `--outdir` are required and a test run writes only where you say
(`tests/test_site_defaults.py` runs the profile against a decoy site file that sets every one of them).

Measured on the workstation, natively, with curator v0.1.6.11, Nextflow 25.10.4 and a scratch Nextflow home
(`tests/with-test-home.sh`): the command above, from a checkout at commit 99e54bf, completed with 24 tasks
succeeded in 2 m 32 s (Nextflow's own summary) and wrote the files listed in [the output](output.md). The remote form,
`nextflow run chd-atlas/gene-literature-curation -r <revision> -profile test`, was not run: it fetches a revision from GitHub, and
`-profile test_full` is the same data under another name (not run). The launcher itself may fetch nf-core/configs and the
nf-schema plugin unless `NXF_OFFLINE` is set and the plugin cached. The site names no `key_env`, so the run uses no secret: the scratch home of `tests/with-test-home.sh` defines dummy ones, and an earlier run against a home that defined none completed the same way (exit 0). **Without
`--atlas`** the run stops at start, before any process, with `Missing required parameter(s): atlas`.

Most sites hold the scripted answers of one gene, and `-profile test` uses the one-gene `shadow.GATA4` site, so the profile
runs one gene. The `mixed`, `nothing` and `both` scenarios have one site that serves both genes; they are not run by the profile.
`tests/data/e2e/README.md` lists the scenarios.

The scripted fake backend counts as a qualified model in curator's register (a synthetic `reference` entry), so
`--triage_shadow auto` does **not** shadow the screen here: the test profile and the whole-pipeline tests run the non-shadow
triage, in which the check answers only the hits the combine owes it (9 of GATA4's 18 hits in the measured run). No real site
runs that today (the screen is always shadowed there), so shadowed triage is not exercised by `-profile test`.

## A gateway example

A gateway that serves several models behind one endpoint and one token is an `openai_compat` backend with the token as
`LLM_KEY`. Every value in angle brackets is a placeholder for your own.

**Run as written, with the command below, this site is refused at start.** Its four capable roles are `claude_code`, which the
pipeline refuses under a container engine (`singularity`) and under Slurm, and a `claude_code` model is the only kind curator's
register holds an entry for (a `reference` one) in those roles. The four roles are placeholders for models that hold a `pass`
entry in the capable roles; none does today, so there is no site that can run this command yet. Only the screen role on the
gateway is as it would be, and the screen runs shadowed:

```yaml title="site.yaml (outside any repository)"
roles:
  triage-screen:
    id: gateway-screen
    kind: openai_compat
    model: <model id the gateway accepts>
    key_env: LLM_KEY
    settings: { temperature: 0, seed: 0, max_tokens: 256, base_url: "<gateway base URL>" }
    context_tokens: 8192
    concurrency: 4
  triage-check:
    id: check
    kind: claude_code
    model: claude-haiku-5-5
    context_tokens: 200000
    concurrency: 2
  extract:
    id: reader-a
    kind: claude_code
    model: claude-sonnet-5-5
    context_tokens: 200000
    concurrency: 2
  blind-read:
    id: reader-b
    kind: claude_code
    model: claude-opus-5-5
    context_tokens: 200000
    concurrency: 2
  judge:
    id: judge
    kind: claude_code
    model: claude-opus-5-5
    context_tokens: 200000
    concurrency: 1
```

```bash
nextflow secrets set LLM_KEY <the gateway token>
nextflow run chd-atlas/gene-literature-curation -r <release> -profile <your institution's nf-core profile>,singularity \
   --input samplesheet.csv --atlas <atlas checkout> --site_config site.yaml \
   --reviewer "<name>" --outdir <OUTDIR>
```

(This command was not run: no gateway is available here, and a site that passes start-up is not yet possible.) What was measured on the site above is its
`chd-curator check-site` verdicts at curator v0.1.1, with the base URL replaced by an `example.invalid` URL and the model by
a made-up id:

- `check-site --site site.yaml` exits 2 with `triage-screen: openai_compat:<model>@<hash> is not qualified for this role`;
- `check-site --site site.yaml --shadow-role triage-screen` exits 0 with `site ok: 5 role(s) configured, 1 in shadow`,
  which is what the pipeline does under `--triage_shadow auto`;
- the same site with gateway models in those four roles (`triage-check`, `extract`, `blind-read` and `judge`; one in `extract`
  and another in `blind-read`, because curator refuses one model in both), and the screen shadowed, exits 2 with one `is not
qualified for this role` line for each of those four roles.

So a gateway model can fill the screen, shadowed. To fill any other role it needs a `pass` entry in the register for that
role, and a model on a gateway is a different model key from any model recorded there, so no recorded score carries over to
it. A gateway's context limits, its rate limits, whether it honours a JSON-schema `response_format` and how thinking is
switched on or off are not recorded here: nothing in this repository measured them.

A `claude_code` role runs the Claude Code executable. The pipeline refuses, at start and naming the role, any site where a
`claude_code` role would run in a container or under an executor other than `local`: Claude Code runs only under the local
executor, outside containers, so a site that uses it runs without a container engine. When a role maps to `claude_code` and
`PREFLIGHT` runs natively on the local executor, it also runs `claude --version` (30 s at most) and stops the run with exit 2
(`nextflow run` itself exits 1) when `claude` is missing, hangs or exits non-zero: `claude does not run (its last line: <what
claude printed>): install Claude Code and log in, or map no role to claude_code`. It needs the `timeout` command for that
(GNU coreutils; a stock macOS has none, and the run then says so, with the fix, instead of reporting a claude that does not
run). A site with no such role is not asked, and neither is a run under a container engine or a scheduler: the start-up check
above refuses the role by name there. (`chd-curator check-setup` makes the same check in step 2 of the Quick start.)

## Container profiles

`-profile singularity` and `-profile apptainer` run every process but `CLUSTER_ASK` (which needs the host's `ssh` and
`rsync`) and `RUN_STATUS` (which only prints) in the curator image above, pulled from GHCR.
Both profiles bind the atlas read-only and the answer cache read-write, each at its real path (symbolic links resolved: curator's
scratch roots link to resolved paths), and the workflow creates the answer-cache folder on the host before the first task. A test records the arguments the profile
hands the engine (`tests/default.nf.test`, with a fake `docker` on the `PATH`), and Apptainer accepted them in the runs measured below.
**A container run has no site with real models that passes start-up today** (see the note at the top of this page), so container runs
are not supported for a real gene. The pipeline also carries the template's `podman`, `shifter` and `charliecloud` profiles, and a `wave` profile; none
of them has been run with this pipeline. `docker` ran once, in CI, and stopped at `TRIAGE_APPLY` (below).
Without an engine profile the processes run natively and expect `chd-curator` on the `PATH`.

**What has run in containers.** Two runs of the download workflow (GitHub Actions 51396862422 and 51447068689, the second on commit
c17b40b with 24 tasks) ran the whole test gene, `PREFLIGHT` to `REPORT`, from a downloaded copy with `-profile test,singularity`,
Apptainer 1.3.4 and Nextflow 26.10.9. nf-core tools fetched the curator image from GHCR before the run. They used the test
profile: synthetic data, recorded HTTP answers and scripted model answers, with no live PubMed and no real model. The atlas and
the answer cache lay under the runner's home folder, which that workflow also mounts (`NXF_SINGULARITY_HOME_MOUNT`; Nextflow does
not by default), so the runs do not show that the two binds are enough by themselves. Not run: `-profile apptainer`, Singularity
itself, a scheduler, or a real gene in containers. An earlier Docker run in CI (commit c0f551f) stopped at `TRIAGE_APPLY`, as
the same inputs do natively, because its site scripts no answers.

What the other tests measure is a native run: `chd-curator` installed non-editable on
the `PATH`, as in `.github/actions/native-env`. The image's digest is that of curator v0.1.6.13; the image is labelled with
the atlas commit it pins, which the pipeline does not run, because it always runs the atlas it is given from `--atlas`
(`PYTHONPATH=<atlas>/src`).

**Conda.** `-profile conda` (or `mamba`) gives every process that runs in the curator image, and `CLUSTER_ASK`, which runs in no container
(all but `RUN_STATUS`, which runs in neither), the environment in `assets/curator-environment.yml`: Python 3.12, `pip` and `git` from
conda-forge, and curator installed with pip from the one pinned commit, `params.curator_commit` (the same sha as in
`.github/actions/native-env/action.yml`; `tests/test_curator_pin.py` compares the three). One measured run (not a guarantee): `NXF_VER=25.10.4 nextflow run <repo> -profile test,conda` at commit 2ec035b on a workstation
with a fresh Miniforge 26.9.4-2 (conda 26.9.4) built the environment in 27.8 s (`.nextflow.log`, "Creating env using conda" to
"'conda' create complete"). The environment is 470 MB (`du -sh`) and holds chd-curator 0.1.3 at commit 78632e1 (its
`direct_url.json`); the whole test run took 3 min 7 s, with 27 tasks succeeded. Nextflow keeps the environment under the work
directory's `conda/` folder, so a run with a new `-w` builds it again.

## Local models

The triage screen is the one role a local model fills today, and the site config's `triage-screen` role says which model
it is. A site reaches one in two ways, and either runs under the name `TRIAGE_SCREEN`. Every value below is site-specific:
set it in your own private config, never in this repository.

1. **A server you run (`--screen_route ask`),** on this machine or another one the tasks can reach. Start it yourself, then give
   its address in the site file. The register's screen entries are llama.cpp models, so a role that names one with `use:` needs
   `llama-server`; vLLM or a gateway needs the role written out in full, with no `settings.engine`
   ([A gateway example](#a-gateway-example) shows the form). For DeepSeek, as curator's register records it:

   ```yaml
   roles:
     triage-screen:
       use: deepseek-v4-flash-cpu
       settings:
         base_url: http://127.0.0.1:8080/v1
   ```

   Start `llama-server` (llama.cpp b12246, commit 78ffbaa) with the entry's model file, `-c 32768 -np 4` (4 slots of 8192 tokens,
   as the entry was scored), `-t` with the machine's cores, the flags it lists under `server_args` (`--load-mode none --reasoning off` for this one) and the
   entry's own name, `--alias openai_compat:DeepSeek-V4-Flash-0731-MXFP4@3c272a01d12a`. Curator asks a llama.cpp server what it
   is before its first request, and sends nothing when the name, the slots, the context, the llama.cpp commit or the model file
   is not the entry's; the refusal names each difference, the expected name included. Curator v0.1.6.13 refuses every server for
   the entry `qwen3-30b-a3b-q4km`, on both routes, because it does not find that entry's model file: use a DeepSeek entry. The address is not part of the model's identity, so the role is still the register's entry. No DeepSeek entry
   has passed curator's qualification, so the pipeline runs the screen in shadow by itself: it answers every hit, and the
   check decides. Under `-profile docker`, `127.0.0.1` is the task's own container and not this machine, so give an address the
   container can reach (not measured).

   When the server is down, still loading its model or not the entry's, or the `base_url` lacks its `/v1`, the run says so and
   goes on. In shadow, `TRIAGE_SCREEN` then fails with exit 75 before it asks anything (measured by its module test); it does the
   same when curator, which looks again before the hits after the first four, finds the server gone or replaced. A key the server
   refuses (HTTP 401 or 403), or a role that does not record what its server must be, is a mistake in the site file, and stops
   the run with exit 2. A server that stops replying after the check, or one that is not llama.cpp and is down, is given four hits first: when the model replies to
   none of them the step fails with exit 75 too, after 85 s of retries when the connection is refused, later when the server
   accepts it and never replies. The gene is still packaged on the check's decisions, the log warns `packaged without their screen's answers`, and `genes.tsv`
   names the step. Start the server and `-resume` to add the screen's answers: the steps after it run again, and the other
   models' answers come from the answer cache (measured). In every other case each hit is asked, and the log warns how many got
   no answer, with the first reason; the `failed` column of `triage-screen` in the gene's `report.md` counts them.

   Measured with this entry on the test profile without containers, against a stand-in server that returns scripted answers (no
   model was loaded): 18 of 18 hits answered, and the gene was packaged.

2. **A Slurm job over ssh (`CLUSTER_ASK`, `--screen_route cluster`).** The task, which carries the `cluster_ssh` label and runs on the local
   executor whatever a site's `process.executor` is, copies the requests to the cluster with `rsync`, submits `cluster-ask.sbatch` with
   `ssh <host> sbatch`, polls `sacct`, and copies the answers back. A job that ends in any state but `COMPLETED`
   is cancelled and fails the task with the job id and the state (exit 75, or exit 2 when the job refused its own
   configuration: see below), and the answers that came back stay in the task folder.
   A run on this route needs `cluster_host`, `cluster_dir`, `cluster_curator`, `cluster_llama_server` and
   `cluster_model_file`, and refuses to start (exit 2, naming the missing one) without any of them. The site file's `cluster:`
   section gives `cluster_host`, `cluster_dir`, `cluster_llama_server` and `cluster_model_file`, and `cluster_curator` defaults
   to a path under `cluster_dir` (below), so it is missing only when there is no `cluster_dir` either. The sbatch request needs
   `cluster_partition`, `cluster_memory` and `cluster_job_hours`, which the same section gives as `partition`, `memory` and
   `max_hours`; `cluster_sbatch_args` is needed only when that section lacks one of the three. `cluster_modules`,
   `cluster_poll_seconds`, `cluster_max_empty_polls` and `cluster_max_hours` are optional. The task also refuses a
   `cluster_max_hours` that is not a positive number (hours) or a `cluster_max_empty_polls` that is not a positive whole number
   (exit 2, naming it), and refuses a comma in `cluster_host`, `cluster_dir`, `cluster_curator`, `cluster_llama_server`,
   `cluster_model_file` and `cluster_modules` (the values that travel in `sbatch --export`, a comma-separated list). A space in `cluster_dir` is not refused:
   the paths the task sends over ssh are shell-quoted and both `rsync` copies run with `-s`, which sends the remote path
   without the cluster's shell reading it (measured by the module tests with the fakes, which run the whole task through a
   `cluster_dir` holding a space, one of them through the real local `rsync` 3.2.7 and a fake ssh; not measured against a
   real ssh server). `-s` needs the cluster's `rsync` to be 3.0 or later (the version that added it, from rsync's release
   notes, not measured on a cluster):

   | param                     | what it is                                                                                                                                                                                                                                                                                  |
   | ------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
   | `cluster_host`            | an ssh alias (the pipeline uses `ssh -o BatchMode=yes`, so the login must not prompt)                                                                                                                                                                                                       |
   | `cluster_dir`             | the remote working folder; each task uses `<cluster_dir>/<run id>/<gene>/<task hash>/`                                                                                                                                                                                                      |
   | `cluster_sbatch_args`     | optional: partition, account, cpus, memory and time, one string, used as given (nothing is added). Without it the request is built from the next three                                                                                                                                      |
   | `cluster_partition`       | site file `cluster.partition`: the job's `--partition`                                                                                                                                                                                                                                      |
   | `cluster_memory`          | site file `cluster.memory`: the job's `--mem`                                                                                                                                                                                                                                               |
   | `cluster_job_hours`       | site file `cluster.max_hours`: the job's `--time` (`ceil(hours * 60)` minutes as `H:MM:00`: 1.5 is `1:30:00`); a positive number, and not more than `cluster_max_hours`                                                                                                                     |
   | `cluster_curator`         | the `chd-curator` executable on the cluster, a venv's `bin/chd-curator`; by default `<cluster_dir>/curator-<12 hex of the pinned curator commit>/bin/chd-curator`, where `chd-curator check-setup --fix` installs it when this machine's curator was installed from the pinned tag with git |
   | `cluster_llama_server`    | the `llama-server` executable on the cluster                                                                                                                                                                                                                                                |
   | `cluster_model_file`      | the GGUF on the cluster                                                                                                                                                                                                                                                                     |
   | `cluster_modules`         | optional: space-separated modules the job loads first (no commas)                                                                                                                                                                                                                           |
   | `cluster_poll_seconds`    | seconds between `sacct` polls (default 120)                                                                                                                                                                                                                                                 |
   | `cluster_max_empty_polls` | how many polls in a row may return no state before the job is cancelled and the task fails (default 30)                                                                                                                                                                                     |
   | `cluster_max_hours`       | the longest the task waits for the job after submitting it, less if a `process.resourceLimits` time caps the task (see below); then it cancels the job and fails (default 24)                                                                                                               |

   Built from the site, the request is `--partition`, `--cpus-per-task` (the screen entry's own `settings.cores`, read with
   `chd-curator`'s `python -m chd_curator.jobs cores`; a site entry without it is refused, exit 2), `--mem` and `--time`; each value
   is quoted so the cluster's shell reads it as one word. A path in `cluster_dir`, `cluster_curator`, `cluster_llama_server` or
   `cluster_model_file` that begins with exactly `$WORK/` or `~/` is expanded with the cluster's own `$WORK` and `$HOME`, read
   in one ssh at the start of the task (an unset one is refused, exit 2, naming the host and the param; an ssh that cannot read
   them is an outage, exit 75). After that expansion a path must be absolute and hold no `$`: any other form (`$WORKDIR/x`,
   `${WORK}/x`, `~user/x`, a `$WORK` in the middle, a relative path, a bare `chd-curator`) is refused (exit 2) naming the param and
   the accepted forms (an absolute path, or one starting `$WORK/` or `~/`), before anything is copied or submitted: nothing on the
   cluster would expand it, and the job would see a folder literally called `$WORKDIR`. Before the copy and the submit the
   task runs the `python` beside `cluster_curator` (with `-I`) to read the cluster's `chd-curator` version and refuses (exit 2) a
   version other than the one of the `chd-curator` this task runs (the pinned one under `-profile conda`), or a cluster with none
   there, naming both versions and the install command to run on the cluster
   (`uv venv --clear --python 3.12 <venv> && uv pip install --python <venv>/bin/python 'git+https://github.com/chd-atlas/curator@<pinned commit>'`,
   for the folder the pipeline reads). `chd-curator check-setup --fix` runs the same install only when this machine's curator
   was installed from the pinned tag with git: it names the folder after the commit its own curator records, or after its version
   when it records none, and the pipeline reads the folder named after its pin.

   The cluster needs curator installed once, in a virtual environment the site keeps (`cluster_curator` is its
   `chd-curator`; `chd-curator check-setup --fix` installs it at the default path when this machine's curator was installed from the pinned tag with git), and a built `llama-server`: llama.cpp at the commit the
   screen's entry names, built with curator's own job script (`chd-curator job-script llama-build.sbatch`). The job refuses (exit 2)
   a server that does not report that commit, and one built on a node without git by a curator before v0.1.6.13 reports
   `commit unknown` (`llama-server --version` shows it): build it again. The cluster needs no atlas checkout: what `chd-curator ask` reads under
   `--root` for this role is one file, `curator/curator-rules.md`, which the task copies from `--atlas` into a
   small root it ships with the requests (the answers' `rules_digest` is then the digest of the rules that ran).
   If the task is cancelled (Ctrl-C, a Nextflow shutdown) the pipeline asks the cluster to
   `scancel` the job it submitted (the poll's `sleep` runs in the background, so the cancel is served at once: measured with a
   30 s poll, a TERM about a second into the sleep ended the task within the test's 10 s bound). Nextflow's own kill sends TERM to the task's
   launcher, which TERMs the script and then the poll's `sleep`; the cancel is sent also when that `sleep` has already exited
   by the time the script's handler runs (the module test makes that order certain). The task cancels the job too when it has
   not finished after its wait limit (`cluster_max_hours`, or the task's time limit less ten minutes when that is shorter) from the submit, when it ends in a state the poll does not wait on (`PREEMPTED`, say), and
   when `sacct` fails five times in a row or returns no state `cluster_max_empty_polls` times in a row. A job killed outright (the Nextflow process or the machine dies without
   running its handlers) is not cancelled: check `squeue` on the cluster. Before it submits, the task removes any
   answers file, sidecar and `job.log` left in its remote folder by an earlier try, and after the fetch it fails (exit 75) unless the
   answers file has one row per request.
   The answer cache is not used on this route: nothing is read from it or added to it.

   What a site must know about this route's failures and limits. The task's own exits and cancels below are pinned by
   `modules/local/cluster_ask/tests/main.nf.test`, which runs the task against fakes of ssh, rsync, sbatch and sacct. What
   Nextflow does to a task that outlives its `time` (the kill, its missing exit status, `terminate`) was measured with a
   plain local process on 25.10.4 (see [When a gene does not finish](#when-a-gene-does-not-finish)), not with this task,
   and no test pins it:

   - A cluster failure exits 75. The task's `fail` exits 75 for an ssh, rsync, sbatch or `sacct` failure, for a job that
     ends in any state but `COMPLETED` (`TIMEOUT`, `OUT_OF_MEMORY`, `NODE_FAIL`, `CANCELLED`, `PREEMPTED`, ...) other than
     the refusal below, and for an answers file that is missing or short; 75 is the pipeline's infrastructure status (see
     [When a gene does not finish](#when-a-gene-does-not-finish)), not exit 1's `content`.
   - A configuration refusal exits 2 and stops the run. The task's own refusals (a param, the rules file, `chd-curator` on
     `PATH`, the one-role site) come before anything reaches ssh. A refusal inside the job exits 2 too: the job's scripts
     (`cluster-ask.sbatch`, `serve-and-ask.sh`, `chd-curator ask`) exit 2 for an argument or a configuration they refuse,
     and a job that ends `FAILED` with sacct's `ExitCode` (`<exit>:<signal>`) `2:<signal>` makes the task exit 2, naming
     that exit code. Measured with the fakes: a site whose `server_args` lack `--load-mode none`, which the task's own
     checks do not read, is refused by `serve-and-ask.sh` inside the job, and the task exits 2. A job that ends `FAILED`
     with any other exit code exits 75.
   - The task's own time limit is `cluster_max_hours` plus one hour, set by the module (it drops the `process_single`
     label, whose 4 h `time` would outrank it, and runs on the local executor whatever the site's default is). The task
     itself gives up on the job after `cluster_max_hours`, cancels it and exits 75, so a job that is merely slow
     does not reach Nextflow's own kill (which has no exit status, 2147483647, and which `conf/base.config` treats as
     infrastructure that stops the run). A `process.resourceLimits` `time` below `cluster_max_hours` plus one hour replaces
     the task's limit, and Nextflow kills the task at that cap, so the task then waits for the job at most the cap less ten
     minutes (kept for the copy back and the cancel): `min(cluster_max_hours, the task's time limit - 10 min)`. A wait capped this way
     counts from the start of the task's script (the ssh round trips before the submit use it up; the `cluster_max_hours` wait counts from
     the submit), and in either wait the poll sleeps at most what is left of it, so a `cluster_poll_seconds` longer than that does not carry the task past its deadline (measured for the capped wait by the module's
     60 s poll test; a poll of 600 s or more against a cap is not run). Its
     `waits at most ... for job` line prints the wait it uses, and it exits 2 before anything reaches ssh when that is not
     positive (a cap of ten minutes or less), naming the cap and `cluster_max_hours`. `conf/test.config` sets such a cap
     (`time: '1.h'`; under `-profile test` the task printed `task time limit 1h`), so a cluster-route run under that profile has
     a 1 h limit and waits at most 50 minutes (measured by the module test) whatever `cluster_max_hours` says. Queue wait
     counts toward `cluster_max_hours`.
   - The poll loop waits while the job is `PENDING`, `RUNNING`, `CONFIGURING`, `COMPLETING`, `REQUEUED`, `RESIZING` or
     `SUSPENDED` (or sacct names no state); any other state ends it. `COMPLETED` ends it with no cancel; a job in any other
     state that ends the loop (`PREEMPTED`, say) is `scancel`led by the task before it fails.
   - The task's remote folder `<cluster_dir>/<run id>/<gene>/<task hash>/` stays on the cluster; nothing removes it.

**The cluster route, measured on the test profile** (2026-11-28, Nextflow 25.10.4, curator v0.1.1). The run was `-profile test` (GATA4), with the screen
on that route: a CPU model served by llama-server in one Slurm job. Every other role kept the test profile's scripted answers. The
job answered 18 of 18 requests with no failed row, in 4 min 11 s, at a 145 GB memory peak. The package matched an ordinary test
run's except `package.json` (the screen's model and verdict), `report.json`, `report.md` and the review pages' build time.

**On real genes**, with the register's `deepseek-v4-flash-cpu-think` on 64 cores: 102 of 102 requests of TBX20 answered in a job of
1 h 25 min (2026-12-02), and 13 of 13 of NKX2-6 in 4 min 28 s, at the same 145 GB peak (2026-12-26), and in 4 min 30 s with curator v0.1.6.13 and a server that reports its commit. The times are the jobs' own,
without the wait in the queue.

The GGUF may sit on a network filesystem. The server is started with `--load-mode none`, which reads the
whole model into memory before serving, because a model memory-mapped from a network filesystem was measured generating at
0.08-0.9 tokens per second (curator's CPU benchmark). The job's memory must therefore hold the model file:
set it in the site file's `cluster.memory` (or `cluster_sbatch_args`). The same holds for a server you start yourself.

## When a gene does not finish

The pipeline treats a task by its exit status alone, and `kind` in the summary follows that status (exit 1 is `content`,
every other status `infrastructure`), **not the cause**:

- **Exit 1 drops that gene** (a shadowed screen and a failed `REPORT` excepted: see the last bullet and the `packaged` rule below). Its tasks stop, the other genes go on, and the run finishes. The failure is appended to
  `<outdir>/pipeline_info/failed_tasks.tsv`, named in the log, and listed in `<outdir>/pipeline_info/genes.tsv` as `failed`
  with `kind` `content`. **Every exit 1 is classed `content`**, whatever its cause, and curator's exit 1 is still more than
  content in these places: a request that has an error row for a reason other than an exhausted transient error (a refused
  answer, a context overflow), and a file that cannot be read. A missing file under `set -e` exits 1 as well. `TRIAGE_APPLY`'s
  "N hit(s) still await the check" is exit 1 and so `content`: a hit is owed when the check was never run on it, was
  unreachable or returned an answer curator refused, and the row does not say which, so curator cannot tell an outage from
  content there. (Since curator v0.1.2 a PubMed or VariantValidator outage is not exit 1: see the next bullet.)
- **Exit 75 is infrastructure, and treated like exit 1.** The task's gene is dropped, the run goes on, and the failure is
  recorded with `kind` `infrastructure` (the cluster, ssh, the job, the model server or a service the task calls failed,
  which says nothing about the gene). Two sources: curator's own status for an outage, and the pipeline's own mapping.
  Curator exits 75 (read from its README and code at v0.1.2, and for `ask` from its `--help` at v0.1.3; measured for `SEARCH` only: see below) when PubMed is
  unreachable or answers HTTP 429 or 5xx in `search` and `triage-requests` (`SEARCH`), `texts` (`TEXTS`, its PubMed step), `merge` (`MERGE`, when it adds a
  Publication) and `abstracts` and `add-publication` (which the pipeline does not run);
  when VariantValidator is unreachable or answers HTTP 429 or 5xx in `normalise` (`PLACE`); and in `ask`, when `--allow-errors` is not
  given (`EXTRACT`, `BLIND_READ` and `JUDGE`) and every error row is an exhausted transient error (a backend unreachable, HTTP 429
  or 5xx, a `claude_code` call timing out or reporting an API error of 429, 5xx or a failed connection), or when the
  preflight's `claude --version` times out (with or without `--allow-errors`). One error row that is not transient makes it exit 1. The pipeline maps
  `CLUSTER_ASK`'s ssh, rsync, sbatch and job-state failures to 75 (below), and a 75 that curator itself exits stays 75: `CLUSTER_ASK` maps a job that ends `FAILED` with any exit code but `2:` to 75, which includes a job whose own exit code is `75:0` (measured with a fake `sacct` reporting 75:0). Measured by `tests/pipeline.nf.test`: with GATA4's search answered by HTTP 503 from a copy of the test cassette, `SEARCH`
  exits 75, `genes.tsv` lists GATA4 as `failed` at `SEARCH` with `kind` `infrastructure` and exit 75, `TRIAGE_APPLY` and `TEXTS` do not run, and
  the run exits 1 (the test asserts each); the same test failed at curator 3e9c7b9 (`SEARCH` exit 1, `content`).
  Every exit other than 1 and 75 that is not retried stops the run.
- **Exit 2 stops the whole run**, whatever its cause, with the one exception below, and is recorded `infrastructure`. Curator
  uses exit 2 for usage and configuration problems (an unqualified model, a bad argument), but also for a content refusal in
  `merge` (an inconsistent batch) and in `assemble` (a judge finding with no publication, a blind-only finding with no
  decision): one gene's bad batch stops every gene's run. `BASE` passes curator's own status through, so its refusal (an
  interrupted `integrate`'s leftover folders, say) stops the run too, with curator's message in the task's `.command.err`.
- **The codes nf-core retries** (out of memory, killed by a signal: 104, 130-145 and 175-177) are retried once. A retry that
  fails stops the run, unless it exits 1 or 75 (the gene is dropped). Any other exit stops the run. Measured by
  `tests/pipeline.nf.test`: a `REPORT` task that exits 143 once (a `chd-curator` double refuses its first call) is resubmitted
  once, the second attempt completes, the gene is `packaged` and `failed_tasks.tsv` records nothing; and a task that exits 2
  (`MERGE`, for one gene of two) stops the whole run, is recorded `infrastructure`, and a gene still in progress when the stop arrives is not packaged (not a matter of timing: `PACKAGE` takes every gene's answers grouped, so no gene is packaged while another has a model task unfinished; see below). A
  retry that itself fails is **not measured** (read from the code); `CLUSTER_ASK`'s cancel test exits 143 under a test-only
  `terminate`, so it does not go through this strategy.
- **A task that outlives its `time` stops the run.** On the local executor Nextflow kills it; the kill has no exit status
  (2147483647), which the strategy treats as infrastructure and `terminate`s, with no retry. Measured with a 3 s limit on
  25.10.4; it holds for any local task, a long `claude_code` reader included, so size `time` for the model processes.
- **A check outage is not a failed task; a screen outage can be (exit 75).** The check, and the screen on the `ask` route,
  run `ask --allow-errors`, so an unreachable gateway writes error rows, and the gene fails only when the check goes
  unanswered. A screen task that fails drops its gene out of shadow; in shadow the gene goes on (the last bullet below).
  - When both roles are unanswered, as with `tests/data/site/fake.yaml`, which scripts no answers (18 hits, every row an error
    row; measured), the gene fails later, at `TRIAGE_APPLY` (exit 1, `content`, "N hit(s) still await the check"), and
    `genes.tsv` names `TRIAGE_APPLY`, not the role that failed. A check outage alone is expected to end the same way (not
    measured separately).
  - On the `ask` route a screen-only outage does not cost the gene in shadow, where every screen entry of today's register runs.
    `TRIAGE_SCREEN` exits 75 there when curator will not ask the llama.cpp server it finds, and when a gene has more than four hits and the model replies to none of the first four (both
    measured by its module test). Otherwise a hit with no
    answer is an error row, which goes to the check, and the log warns how many there are.
  - On the `cluster` route a screen failure is a failed task, because `CLUSTER_ASK` exits 75, or 2 when the job refused its
    configuration, which stops the run (both measured by its module test). What follows for a failed task is the next bullet's.
  - **A shadowed screen that fails keeps its gene.** In shadow the check decides every hit, so when the screen task fails
    with exit 1 or 75 the gene goes on with no screen answers and the check decides every hit; out of shadow the gene is
    dropped. `genes.tsv` lists the gene as `packaged` with one row naming the process (`TRIAGE_SCREEN`), its `kind`, `exit`
    and `work_dir`, and the log warns `packaged without their screen's answers: ...`. The triage record has no screen answers
    file, so `qualify triage` has none to score. For a gene that kept its screen file, `chd-curator qualify triage <GENE>` takes
    `--screen` with that file, one `--check` for each check round the triage record holds, in order (`<GENE>.triage-check-1.answers.jsonl`,
    then `<GENE>.triage-check-2.answers.jsonl` when a follow-up round ran; see [the output](output.md)), `--run` with the run id, `--site` with the site config (its `triage-screen` role) and `--gold-root <atlas>` (`--site` is required in v0.1.2, `--gold-root` defaults to `.`; read from its code, the command was not run). The pinned
    curator takes `--check` more than once and merges the rounds as `triage-combine` does (read from the command's `--help` at v0.1.3; the command was not run). Measured with the cluster fakes and an ssh that cannot make the
    remote folder (exit 75) on the shadow GATA4 site: the gene is packaged, the run exits 0, `genes.tsv` has the one
    `packaged` row, and the triage record has no screen answers file. A `-resume` runs the screen again (measured on the `ask` route).

The cause is in the task's work folder, whose path `genes.tsv` gives: read its `.command.err` and `.command.out`.

- **Nothing to read: neither of the above.** A gene whose triaged hits are all excluded (or already cited) has no paper to
  read, and curator's `batch` says so with exit 2 and the line `error: <GENE>: no paper to read`; only the `BATCH`
  process recognises that line. The gene is finished as `nothing to read`: **nothing failed**, the run goes on and exits
  0 unless another gene failed, and the gene's triage decisions are published under `<outdir>/<GENE>/` (with its `triage/` record). It gets **no package, no review page and no
  report**, because curator's `review-page` refuses a run that only triaged. The owner reads such a gene's triage
  decisions in the published `curation/literature/<GENE>.yaml`, and they reach no `chd-curator integrate`. Any other exit
  2 from `BATCH` still stops the run.

**No package appears until the run's last model task has finished.** `PACKAGE` takes each gene's model answers grouped across
genes in one step (`subworkflows/local/finish/main.nf`), so it starts only when no gene has a model task left. By that code (measured for one case: `tests/pipeline.nf.test` stops the run at one gene's `MERGE` exit 2 and asserts neither gene has a `package.json`; the Ctrl-C case is read, not measured): a stop before then (one gene's exit 2, a Ctrl-C) publishes no package for any gene, `genes.tsv` lists the genes
that had finished as `failed` with kind `infrastructure`, and only `-resume` recovers them. A `-resume` first moves each gene's
earlier folder in `--outdir` aside, to `<outdir>/superseded/<start>/<GENE>/` (see [What `--outdir` already
holds](#what---outdir-already-holds)).

`genes.tsv` lists every gene of the samplesheet as `packaged`, `nothing to read` or `failed`, with the process that failed,
whether it was `content` (exit 1) or `infrastructure`, and the task's work folder (see [the output](output.md)). A gene is
`packaged` once its `PACKAGE` has emitted, noted at that moment, so a stop during `REPORT` (or in another gene's `PACKAGE`) still lists the
genes whose package was written as `packaged`; a gene whose `REPORT` then failed has a `packaged` row naming `REPORT`, and the run exits
1 all the same (see [Exit status](#exit-status)). A gene is `nothing to read` only when the run reaches its end (that list is read when
the last gene's `BATCH` output has come in), so a stop before then, an exit 2 or a Ctrl-C, lists as `failed` a gene that had nothing to read;
a `-resume` runs the tasks that did not finish. A run deletes an earlier run's
`pipeline_info/genes.tsv` and `pipeline_info/failed_tasks.tsv` when it starts, before the schemas are checked (a test
covers it, on a samplesheet the schema refuses). So a run that a schema refuses writes no `genes.tsv`, and a run refused
later by the start-up checks after `PREFLIGHT` (the samplesheet rows, the site, `--outdir`) writes `genes.tsv` with its header row
alone (measured on 25.10.4; no test covers the header row); a refusal by `BASE` writes a failed row instead. Any run refused
after that deletion, the `--outdir` refusal included, has therefore already deleted the earlier run's two files: that is the
cost of deleting them first. A run refused because a path, or its launch folder, lies inside `--atlas` is refused before
the deletion and keeps them (tests plant both files for an `--outdir` inside the atlas, and `genes.tsv` alone for a
launch folder inside it). `--help` deletes nothing.
Tests cover a stop during `REPORT` (exit 2) with two packaged genes and a stop at one gene's `MERGE` (exit 2, `tests/pipeline.nf.test`); the other stop cases above are not covered by a test.

### Exit status

The run exits 0 when every samplesheet gene is `packaged` or `nothing to read` and no gene's `REPORT` failed (a `packaged` gene with a recorded screen
failure counts as packaged). A gene whose `REPORT` failed (exit 1 or 75) is `packaged` in `genes.tsv` with a row naming `REPORT`, and the run still exits 1: `RUN_STATUS` counts a gene `failed` until its `REPORT` has finished (measured by `tests/pipeline.nf.test`, which fails the `REPORT` of a gene whose shadowed screen also failed). When any gene ends `failed`, a last task, `RUN_STATUS`, fails the run with exit 1, and its
error is `<n> of <m> gene(s) failed: <GENE> (<PROCESS>, <kind>), ... -- see <outdir>/pipeline_info/genes.tsv` (`<n>`
counts the failed genes, `<m>` every samplesheet gene): one item per recorded failure of each gene `RUN_STATUS` counts as failed (a gene whose `REPORT` failed included, though `genes.tsv` lists it
`packaged`), so a gene that failed in two processes is listed twice. `RUN_STATUS` runs only once every gene's path has ended, and under its own `errorStrategy
'finish'`, which outranks `conf/base.config`'s (that one ignores exit 1), so the files still being published are published
in full first (measured with a toy pipeline on 25.10.4: see `modules/local/run_status/main.nf`). The end of the run writes
`genes.tsv` in this case too. `tests/pipeline.nf.test` measures a run of two genes in which one fails: the run exits 1 with
that error, `genes.tsv` names the gene, and every file the other gene's `PACKAGE` and `REPORT` wrote is published with the
same bytes; `tests/startup.nf.test` measures a run whose one gene fails. A run that stops on its own error first (an exit
2, say) runs no `RUN_STATUS` and reports that error (measured: the `BASE` refusal of `tests/default.nf.test`). Automation
therefore reads a run with any failed gene as failed, a multi-gene run included; `genes.tsv` says which genes.

### What `--outdir` already holds

Each gene's results are published into `<outdir>/<GENE>/`. A run that is **not** a `-resume` is refused at start, before
`BASE`, when that folder already exists: the run would publish beside an earlier run's results, and `chd-curator integrate`
could take the earlier package. Move the folder out of `--outdir` (integrate its package first if you want it: integrating copies it and removes nothing), or give a new `--outdir`. A `-resume` moves the folder itself, to
`<outdir>/superseded/<start>/<GENE>/` before `BASE` (`<start>` is the run's start time in UTC, `yyyyMMdd'T'HHmmss'Z'`), logs
one warning per moved folder, and never deletes; cached tasks then publish their outputs again into the emptied place. If the
destination exists or the move fails, the run is refused at start, naming both paths. Without the move, a resume that ends a
gene differently (a package, then nothing to read) left the earlier package beside the new outcome (measured on 25.10.4, before the move existed,
with `tests/data/e2e/site/shadow.NKX2-5.yaml` then `nothing.NKX2-5.yaml`). Runs of different genes can share one `--outdir`,
and so its answer cache; each gene folder holds one run's outcome. They then also share `pipeline_info/`, in which every run deletes
`genes.tsv` and `failed_tasks.tsv` and rewrites `curator_version.txt`: the second run erases the first's record of which genes
failed. `--gene` therefore defaults `--outdir` to `<results>/<SYMBOL>`, one folder per run.

A `-resume` reuses the tasks an earlier attempt cached, so it is checked against `pipeline_info/curator_version.txt` in its
`--outdir`, which names the curator of the last run whose start-up checks passed there. When the curator `PREFLIGHT` finds
now is not the one in that file, the resume is refused at start, before the folder is moved, naming both versions; resume
with the earlier curator, or start a new run with a new `--outdir`. A resume whose `--outdir` holds no such file (a new
`--outdir`, say), or a file that is empty or cannot be read, is refused too, because it cannot check which curator its cached
tasks came from: resume with the `--outdir` of the run it resumes, or start a new run without `-resume`. `tests/resume.nf.test`
measures the refusals (another curator, no file, an empty file, an unreadable one). The
file is rewritten only when the start-up checks pass, so a refused resume leaves it as the earlier attempt wrote it, and
writes none into a new `--outdir`. The check reads the record in `--outdir`, not the session that `-resume` picks up: when
runs of different genes share an `--outdir`, the record names the last of them to pass its start-up checks there, which
need not be the run being resumed (read from the code, not measured).

### Failure records and `--outdir`

`conf/base.config` writes the failure record, `pipeline_info/failed_tasks.tsv`, through `java.io.File` under
`params.outdir`, so `--outdir` must be a local path: a remote one (`s3://`, `gs://`) is **not supported**.

## `-resume` and the answer cache

`-resume` reuses the tasks whose inputs are identical, contents included. The atlas and the site's register are read by
path, so Nextflow cannot see them change: `PREFLIGHT` (which resolves the genes through the atlas and reads the register) and
`BASE` therefore never cache and always run again on a resume, and `BASE`'s output is part of every later task's inputs.

`base.json` holds the atlas's `HEAD` commit, the digests of a gene's three mutable files (its literature file,
`curation/publications.yaml` and `curation/.id_registry.yaml`) and the digest of every text folder under
`local/literature/texts/`. A resume therefore re-runs every task of every gene whenever the atlas has a new commit, even one
that touches nothing the run read (`SEARCH`, `TEXTS` and `PLACE` go to the network again), and re-runs only `PREFLIGHT` and
`BASE` when the digests are unchanged. `tests/resume.nf.test` covers the unchanged case, and a change of `curation/publications.yaml`
in the copy of the atlas it uses (an edit that is not committed, which changes the digest and re-runs every task); a new commit
that leaves the digests alone is not tested, and by the code it changes `base.json` through the commit hash. **An uncommitted edit is invisible to `-resume`**: the
atlas's code, the rules (`curator/curator-rules.md`) and the schemas are read through `--atlas` and are not task inputs, so
an edit to them that is not committed reuses answers made under the old rules; commit it, or run without `-resume`.

The model **answer cache** is separate from Nextflow's cache: validated answers are kept in `--answer_cache` (default
`<outdir>/answer-cache`), keyed by input, and a later run, resumed or not, reuses them without calling the model. A screen's
`llama-server` has to be up even then, because curator asks it what it is before it looks in the cache. The
`CLUSTER_ASK` route does not use it: a `-resume` reuses its finished task as it does any other, and a run that is not a resume
submits the job again. A task whose job completed is finished even when some hits came back without an answer (the log warns how
many): to ask again, delete that task's folder under the work directory and `-resume`. Changing any `--cluster_*` value the task
reads, the polling and waiting ones included, submits a finished job again too. Replacing the model file or the `llama-server`
under the same path on the cluster does not: the pipeline sees only the path.

## Core Nextflow arguments

> [!NOTE]
> These options are part of Nextflow and use a _single_ hyphen (pipeline parameters use a double-hyphen)

### `-profile`

Use this parameter to choose a configuration profile. The pipeline also loads the configuration of every institution in
[nf-core/configs](https://github.com/nf-core/configs) when it runs (from `params.custom_config_base`), so your institution's
profile name works if it is listed there. Several profiles can be loaded, for example `-profile test,singularity`; they are
loaded in sequence, so later profiles overwrite earlier ones.

If `-profile` is not specified, the pipeline runs locally and expects `chd-curator` on the `PATH`.

- `test`: GATA4 from search to a package, with no network request from any task, on the synthetic data in `tests/data/e2e` (see [The test profile](#the-test-profile)). Needs `--atlas`, `--reviewer` and `--outdir` (it takes no value from your own site file, so none of them has a default there).
- `conda`, `mamba`: build the curator environment from the pinned commit (see [Container profiles](#container-profiles), under Conda); no container engine, so a `claude_code` role is allowed.
- `singularity`: ran the test profile in CI, with Apptainer; `apptainer`: not run (see [Container profiles](#container-profiles)).
- `podman`, `shifter`, `charliecloud`, `wave`: the template's generic profiles; not run with this pipeline. `docker` ran once, in CI, and stopped at `TRIAGE_APPLY` (see [Container profiles](#container-profiles)).

### `-resume`

See [`-resume` and the answer cache](#-resume-and-the-answer-cache). You can also supply a run name to resume a specific
run: `-resume [run-name]`; `nextflow log` lists previous run names. A `-resume` is refused at start when `--outdir` holds no
usable `pipeline_info/curator_version.txt` (absent, empty or unreadable). The file is written only once the start-up checks
pass, so resuming a first attempt that was itself refused at start is refused, and so is a resume into a new `--outdir`: start
those again without `-resume` (see [What `--outdir` already holds](#what---outdir-already-holds)).

### `-c`

Specify the path to a specific config file (this is a core Nextflow command). See the [nf-core website documentation](https://nf-co.re/usage/configuration) for more information.

## Custom configuration

### Resource requests

Each process has a default set of requirements for CPUs, memory and time, from `conf/base.config`. A process whose job exits
with one of the retried codes (104, 130-145, 175-177) is resubmitted once. To change the requests, see the nf-core pages on
[customising process resources](https://nf-co.re/docs/running/configuration/nextflow-for-your-system#customize-process-resources).

Two process settings are part of the pipeline: `PLACE` runs one task at a time (`maxForks 1`, because VariantValidator
answers one request a second), and each model process runs at most `--max_model_tasks` tasks at once. A site selector can
override `PLACE`'s `maxForks 1` (a `withLabel: 'network'` or `withName: 'PLACE'` block that sets `maxForks` wins over the
module's own directive, by Nextflow's rule that configuration beats a script's directives; not measured here) and break
VariantValidator's limit, so leave `maxForks` alone for `PLACE`. A `claude_code` role must stay on the local executor, and so
must the processes that call a cluster (`withLabel: 'cluster_ssh'`).

`EXTRACT`, `BLIND_READ` and `JUDGE` are one module, `ASK_BATCH`, under three names. A `withName` selector on `EXTRACT` still
sets `EXTRACT` alone, but Nextflow also tries every selector against the module's name, so any pattern that matches
`ASK_BATCH` sets all three:

- `withName: 'ASK_BATCH'`, and also a pattern written for other processes, such as `'.*BATCH'` or `'.*ASK.*'`. Name the
  process you mean (`'BATCH'`).
- A negated selector that does not name the module: `'!.*EXTRACT'` no longer spares `EXTRACT`. Name both
  (`'!(.*EXTRACT|ASK_BATCH)'`), or give `EXTRACT` a selector of its own, which wins over the module's.

To set every process but the capable-model ones, use their label: `withLabel: '!tier_capable'`.

## Running in the background

Nextflow handles job submissions and supervises the running jobs. The Nextflow process must run until the pipeline is finished.

The Nextflow `-bg` flag launches Nextflow in the background, detached from your terminal so that the workflow does not stop if you log out of your session. The logs are saved to a file.

Alternatively, you can use `screen` / `tmux` or similar tool to create a detached session which you can log back into at a later time.
Some HPC setups also allow you to run nextflow within a cluster job submitted your job scheduler (from where it submits more jobs).

## Nextflow memory requirements

In some cases, the Nextflow Java virtual machines can start to request a large amount of memory.
We recommend adding the following line to your environment to limit this (typically in `~/.bashrc` or `~/.bash_profile`):

```bash
NXF_OPTS='-Xms1g -Xmx4g'
```
