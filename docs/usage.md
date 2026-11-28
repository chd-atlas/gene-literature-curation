# chd-atlas/literature-pipeline: Usage

> _Documentation of pipeline parameters is generated from the pipeline schema (`nextflow_schema.json`); the tables below
> list the same parameters, grouped as the schema groups them._

## Introduction

The pipeline takes each gene of a samplesheet from a PubMed search to a **proposal package**: the gene's literature file
as the pipeline would write it, the run's evidence, the texts it read, a review page and a report. It writes nothing to
the atlas; a curator reviews the page and, on approval, integrates the package with `chd-curator integrate`. The
README has the flow diagram and the step table.

What a run needs, in the order this page covers it:

1. [a samplesheet](#samplesheet-input);
2. [a site config](#the-site-config-and-its-backends) naming a backend for each of the five model roles;
3. [a Nextflow secret](#keys-and-secrets) for the key that config names, if it names one;
4. an atlas checkout (`--atlas`, only read) and a reviewer name (`--reviewer`);
5. [an engine and a scheduler](#container-profiles): none for a native run, `singularity` or `apptainer` for a container run.

## Samplesheet input

One row per gene, comma-separated, with a header row (`assets/schema_input.json` is the definition):

```csv title="samplesheet.csv"
gene
GATA4
NKX2-5
```

| Column     | Required | Rule |
| ---------- | -------- | ---- |
| `gene`     | yes | The gene symbol as typed (approved, alias or previous): letters, digits, `.`, `_` and `-`, starting with a letter or digit. The run is refused at start if the atlas does not resolve it, if the gene is not published in the atlas, or if two rows name one gene. |
| `mode`     | no | `new` (the default and the only value). `backfill` is refused: curator's `assemble` needs `--verifier` for a backfill (its blind pass records no `extracted_by`) and the pipeline has no source for that name. `reread` is refused: curator's `batch` does not plan a reread yet. |
| `start_at` | no | `search` (the default) or `batch`. `batch` starts at the reading batches, from a `state` folder. `judge` is not available: fix rounds are not part of this pipeline. |
| `state`    | with `start_at: batch` | An existing folder that `chd-curator export-state` wrote, holding the gene's texts and exactly one run folder under `local/literature/runs`, both for this gene. Allowed only with `start_at: batch`. |
| `fields`   | never | Reserved for `mode: backfill`, which is refused, so a row that gives `fields` is refused too. |

An [example samplesheet](../assets/samplesheet.csv) has been provided with the pipeline.

## The site config and its backends

`--site_config` is the YAML that maps each of the five model roles to a backend. Keep it outside every repository and
never commit it: it holds no key, only `key_env`, the name of the environment variable a key arrives in. Curator's loader
refuses the common shapes of a pasted secret, but cannot prove a file holds none. The roles, in run order, are
`triage-screen`, `triage-check`, `extract`, `blind-read` and `judge`; `extract` and `blind-read` must be different models.

Every fact in this table comes from curator's README and `chd-curator ask --help` at v0.1.1:

| Backend `kind` | What it is | Secret | Needs a register entry? |
| --- | --- | --- | --- |
| `openai_compat` | a server speaking the OpenAI chat API: a local `llama-server`, or a gateway. `settings.base_url` is where it is. | `key_env` is optional in curator; if set, that variable must be set and non-empty. In this pipeline it must be `ANTHROPIC_API_KEY` or `LLM_KEY`. | Yes: `pass` or `reference` for that role |
| `anthropic` | the Anthropic Messages API | `key_env` is required | Yes: `pass` or `reference` for that role; curator's `reference` entries are all `claude_code` today |
| `claude_code` | the Claude Code executable | none: the pipeline gives the process no secret | Yes, like the others: the register lists `reference` entries for the `claude-*` models of the roles it names |
| `replay`, `fake` | recorded files, or answers scripted in the site config (what the tests use) | none | No |

Curator says: "A model may fill a role only if
`src/chd_curator/workflow/qualification.yaml` records it as `pass` or `reference` for that role; `fail` and absent are
refused." The register is keyed on the backend's kind,
its model and a hash of every setting that is not transport (`base_url`, `timeout_seconds`, `dir`), so a changed setting
is a different, unqualified model. A model the register does not qualify for a role is refused (exit 2) before any call.
**The one exception is `triage-screen`, which may run shadowed** (`chd-curator check-site --shadow-role triage-screen`,
`ask --shadow`): in shadow the check decides every hit. `--triage_shadow auto` (the default) shadows the screen only when
its model is not qualified; `--triage_shadow true` always does. No other role may be shadowed.

The pipeline reads the site at start, in `PREFLIGHT`, with curator's own loader: a role the register refuses stops the run
before any gene is worked on, and so does a `key_env` other than the two names in the next section.

The triage screen is the one role a local model fills today; its three routes (`--screen_route ask|llama|cluster`, default
`ask`) are described under [Local models](#local-models).

## Keys and secrets

The pipeline supports exactly two secret names, `ANTHROPIC_API_KEY` and `LLM_KEY`, and a site's `key_env` must be one of
them (any other is refused at start, before a secret is looked up). Define the one you use as a Nextflow secret, never in a
file, a parameter or the environment:

```bash
nextflow secrets set ANTHROPIC_API_KEY <value>
nextflow secrets set LLM_KEY <value>
```

A secret reaches only the processes that need it. `conf/modules.config` gives each of the five model processes
(`TRIAGE_SCREEN`, `TRIAGE_CHECK`, `EXTRACT`, `BLIND_READ`, `JUDGE`) the one key *its own role's backend* names, and gives no
other process a `secret` directive: not `PREFLIGHT`, not the code processes, not `LLAMA_ASK` or `CLUSTER_ASK`. A role mapped
to `claude_code` is given none. The run is refused before any gene is worked on when a key a role names is not a defined
secret.

## An EBI gateway example

A gateway that serves several models behind one endpoint and one token is an `openai_compat` backend with the token as
`LLM_KEY`. Every value in angle brackets is a placeholder for your own:

```yaml title="site.yaml (outside any repository)"
roles:
  triage-screen:
    id: gateway-screen
    kind: openai_compat
    model: <model id the gateway accepts>
    key_env: LLM_KEY
    settings: {temperature: 0, seed: 0, max_tokens: 256, base_url: "<gateway base URL>"}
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
nextflow run chd-atlas/literature-pipeline -r <release> -profile <your institution's nf-core profile>,singularity \
   --input samplesheet.csv --atlas <atlas checkout> --site_config site.yaml \
   --reviewer "<name>" --outdir <OUTDIR>
```

(This command was not run: no container run and no gateway are available here.) What was measured on the site above is its
`chd-curator check-site` verdicts at curator v0.1.1, with the base URL replaced by an `example.invalid` URL and the model by
a made-up id:

- `check-site --site site.yaml` exits 2 with `triage-screen: openai_compat:<model>@<hash> is not qualified for this role`;
- `check-site --site site.yaml --shadow-role triage-screen` exits 0 with `site ok: 5 role(s) configured, 1 in shadow`,
  which is what the pipeline does under `--triage_shadow auto`;
- the same site with the gateway model also in the `triage-check`, `extract`, `blind-read` and `judge` roles, and the
  screen shadowed, exits 2 with one `is not qualified for this role` line for each of those four roles.

So a gateway model can fill the screen, shadowed. To fill any other role it needs a `pass` entry in the register for that
role, and a gateway DeepSeek is a different model key from any model recorded there, so no recorded score carries over to
it. A gateway's context limits, its rate limits, whether it honours a JSON-schema `response_format` and how thinking is
switched on or off are not recorded here: nothing in this repository measured them.

A `claude_code` role runs the Claude Code executable. The pipeline refuses, at start and naming the role, any site where a
`claude_code` role would run in a container or under an executor other than `local`: Claude Code runs only under the local
executor, outside containers, so a site that uses it runs without a container engine.

## Parameters a run needs

`--input`, `--outdir`, `--atlas`, `--site_config` and `--reviewer` are required. `--atlas` is an atlas checkout; it is
only read, made absolute once at launch, and bound read-only into containers. The atlas's CLI is
`<atlas>/.venv/bin/chd-atlas` unless the environment variable `CHD_ATLAS_CLI` names another, and the atlas's Python code
runs from `<atlas>/src`. `--reviewer` has no default: the page names who reviews it, never a guess. Give parameters on the
command line or in a `-params-file`, never in a `-c` config file.

### Input/output options

| Parameter | Default | Description |
| --- | --- | --- |
| `--input` | required | Path to the comma-separated samplesheet: one row per gene. |
| `--outdir` | required | The output directory. A local directory only: see [Failure records and `--outdir`](#failure-records-and---outdir). |
| `--atlas` | required | The atlas checkout the pipeline reads (never written). Its code runs from here. |
| `--site_config` | required | The site config YAML that maps each model role to a backend. |
| `--reviewer` | required | The name the review page shows as its reviewer. |
| `--answer_cache` | `<outdir>/answer-cache` | A directory of validated model answers, reused across runs. |
| `--max_model_tasks` | 4 | How many model tasks may run at once (each model process has `maxForks` of this). |
| `--run_id` | `nf-` plus the first 12 hex digits of the Nextflow session id | The run id, one path component; `-resume` keeps the session id. |
| `--triage_shadow` | `auto` | `auto`: run the triage screen in shadow only when its model is not qualified; `true`: always shadow. |
| `--screen_route` | `ask` | Where the triage screen runs: `ask` (the site's own backend), `llama` (a local server in the pipeline's llama container) or `cluster` (a job over ssh). |
| `--run_on` | today | The date the search records, `YYYY-MM-DD`. |
| `--batch_budget_kb` | curator's own default | The text budget per reading batch, in kilobytes. |
| `--http_cassette` | none | Hidden, tests only: a folder of recorded HTTP answers curator replays instead of reaching the network. |

### Container options (hidden)

| Parameter | Default | Description |
| --- | --- | --- |
| `--curator_container` | `ghcr.io/chd-atlas/curator@sha256:e0c74bec…923e80f` | The curator image every process but `LLAMA_ASK` and `CLUSTER_ASK` runs in, pinned by digest (curator v0.1.1). |
| `--curator_llama_container` | `ghcr.io/chd-atlas/curator-llama@sha256:d6a3b51e…a622950` | The curator image with the llama.cpp server a local triage screen runs in, pinned by digest (curator v0.1.1). |

### Local model options (hidden)

`--local_model_file` and the `--cluster_*` parameters; see [Local models](#local-models) for each.

### Institutional config and generic options (hidden)

The nf-core template's parameters: `--custom_config_version`, `--custom_config_base`, `--config_profile_*`,
`--publish_dir_mode` (default `copy`), `--monochrome_logs`, `--validate_params`, `--version`, `--help`, `--help_full` and
`--show_hidden`.

## Container profiles

`-profile singularity` and `-profile apptainer` run every process but `CLUSTER_ASK` (which needs the host's `ssh` and
`rsync`) in the two images above, pulled from GHCR; `LLAMA_ASK` uses the llama image and all the others the curator image.
Both profiles bind the atlas read-only and the answer cache read-write. The pipeline also carries the template's `docker`,
`podman`, `shifter` and `charliecloud` profiles, and a `wave` profile; none of them has been run with this pipeline.
Without an engine profile the processes run natively and expect `chd-curator` on the `PATH`.

**State of the images, as measured.** At 2026-11-28T15:16:52Z, with no credentials, an anonymous token was granted for both
GHCR packages (`curator` and `curator-llama`), and `GET /v2/chd-atlas/<image>/manifests/<tag>` answered HTTP 200 for the
v0.1.1 tags with a `docker-content-digest` equal to the pins above: the packages are public. **Not measured: a
`singularity pull`, an `apptainer pull` or a `docker pull`, or any container run of this pipeline**, so the container
profiles are untested. What the tests measure is a native run: `chd-curator` installed non-editable on
the `PATH`, as in `.github/actions/native-env`. The images' digests are those of curator v0.1.1; each image is labelled with
the atlas commit it pins, which the pipeline does not run, because it always runs the atlas it is given from `--atlas`
(`PYTHONPATH=<atlas>/src`).

The pipeline's processes declare no conda environment, so `-profile conda` has nothing to install.

## Local models

The triage screen is the one role a local model fills today. A site reaches one in three ways; each is a
different module that the workflow runs under the name `TRIAGE_SCREEN`, and the site config's `triage-screen`
role says which model it is. Every value below is site-specific: set it in your own private config, never
in this repository.

1. **An endpoint the site already runs.** `TRIAGE_SCREEN` as built: the role is an `openai_compat` backend whose
   `base_url` is that server. Nothing here needs setting.
2. **A server inside the task (`LLAMA_ASK`).** The task starts a `llama-server` from the GGUF file, asks every
   request, and stops it. It runs in the `curator-llama` image (`params.curator_llama_container`) under the
   `local_model_big` label. It needs `params.local_model_file`, the GGUF's path; the file is staged as a link and
   never copied. The server's flags are the role's `settings.server_args` in the site config, which must contain
   `--load-mode none` and `--reasoning on` or `--reasoning off`.
3. **A Slurm job over ssh (`CLUSTER_ASK`).** The task, which runs under the `cluster_ssh` label and is meant for the
   local executor, copies the requests to the cluster with `rsync`, submits `cluster-ask.sbatch` with
   `ssh <host> sbatch`, polls `sacct`, and copies the answers back. A job that ends in any state but `COMPLETED`
   fails the task with the job id and the state, and the answers that came back stay in the task folder.
   It needs these params, and refuses to start (exit 2, naming the missing one) without any of them:

   | param | what it is |
   | --- | --- |
   | `cluster_host` | an ssh alias (the pipeline uses `ssh -o BatchMode=yes`, so the login must not prompt) |
   | `cluster_dir` | the remote working folder; each task uses `<cluster_dir>/<run id>/<gene>/<task hash>/` |
   | `cluster_sbatch_args` | partition, account, cpus, memory and time, one string |
   | `cluster_curator` | the `chd-curator` executable on the cluster |
   | `cluster_llama_server` | the `llama-server` executable on the cluster |
   | `cluster_model_file` | the GGUF on the cluster |
   | `cluster_modules` | optional: space-separated modules the job loads first (no commas) |
   | `cluster_poll_seconds` | seconds between `sacct` polls (default 120) |
   | `cluster_max_empty_polls` | how many polls in a row may return no state before the job is cancelled and the task fails (default 30) |

   The cluster needs curator installed once, in a virtual environment the site keeps (`cluster_curator` is its
   `chd-curator`), and a built `llama-server`. It needs no atlas checkout: what `chd-curator ask` reads under
   `--root` for this role is one file, `curator/curator-rules.md`, which the task copies from `--atlas` into a
   small root it ships with the requests (the answers' `rules_digest` is then the digest of the rules that ran).
   If the task is cancelled (Ctrl-C, a Nextflow shutdown) the pipeline asks the cluster to
   `scancel` the job it submitted; it does the same when `sacct` fails five times in a row or returns no state
   `cluster_max_empty_polls` times in a row. A job killed outright (the Nextflow process or the machine dies without
   running its handlers) is not cancelled: check `squeue` on the cluster. Before it submits, the task removes any
   answers file left in its remote folder by an earlier try, and after the fetch it fails (exit 1) unless the
   answers file has one row per request.
   The answer cache is not used on this route: nothing is read from it or added to it.

For routes 2 and 3 the GGUF must be on a disk that is not memory-mapped from a network filesystem. The server is
started with `--load-mode none`, which loads the model into memory, because a model memory-mapped from a network
filesystem was measured generating at 0.08-0.9 tokens per second (curator's CPU benchmark).

## The test profile

`-profile test` runs GATA4 from search to a package with no network and no model: HTTP is answered from the recorded
cassette in `tests/data/e2e/cassette`, every model role runs on the scripted fake backend of
`tests/data/e2e/site/shadow.GATA4.yaml`, and the atlas is the checkout named by the environment variable `CHD_ATLAS_ROOT`
(at the commit `tests/data/e2e/atlas-commit` pins). The data is synthetic. `chd-curator` must be on the `PATH`.

```bash
CHD_ATLAS_ROOT=<atlas> nextflow run chd-atlas/literature-pipeline -profile test --reviewer <name> --outdir <OUTDIR>
```

Measured on the workstation, natively, with curator v0.1.1 installed non-editable and a scratch Nextflow home
(`tests/with-test-home.sh`): the run completed with 27 tasks succeeded in 2 m 3 s (Nextflow's own summary) and wrote the
files listed in [the output](output.md). The site names no `key_env`, and a run against a Nextflow home that defined no secret at all completed the same way (27 tasks succeeded, exit 0), so the run needs no secret. **Without
`CHD_ATLAS_ROOT`** the run stops at start, before any process, with `Missing required parameter(s): atlas`.

A site holds the scripted answers of one gene (the `mixed` and `nothing` scenarios have one site for two genes), so the
profile runs one gene; `tests/data/e2e/README.md` lists the other scenarios.

## When a gene does not finish

A curator command exits 1 when the gene's content is at fault (a refused answer, a missing text, a validator error), 2 for a
usage or configuration problem (an unqualified model, a bad argument), and anything else is the machine's.

- **Content failure: exit 1.** It ends that gene only. Its tasks stop, the other genes go on, and the run finishes. The
  failure is appended to `<outdir>/pipeline_info/failed_tasks.tsv`, named in the log, and listed in
  `<outdir>/pipeline_info/genes.tsv` as `failed` with `kind` `content`. **Every exit 1 is classed `content`**, whatever its
  cause: a missing file under `set -e` makes a task exit 1 as well, and is recorded as content too.
- **Infrastructure failure: exit 2 stops the whole run**, with the one exception below. The codes nf-core retries (out of
  memory, killed by a signal: 104, 130-145 and 175-177) are retried once, and if the retry fails the run stops. Any other
  exit stops the run. The retry path is **not measured by a test**: no test makes a task exit with one of those codes.
- **Nothing to read: neither of the above.** A gene whose triaged hits are all excluded (or already cited) has no paper to
  read, and curator's `batch` says so with exit 2 and the line `error: <GENE>: no paper to read`; only the `BATCH`
  process recognises that line. The gene is finished as `nothing to read`: **nothing failed**, the run goes on and exits
  0, and the gene's triage decisions are published under `<outdir>/<GENE>/`. It gets **no package, no review page and no
  report**, because curator v0.1.1's `review-page` refuses a run that only triaged. The owner reads such a gene's triage
  decisions in the published `curation/literature/<GENE>.yaml`, and they reach no `chd-curator integrate`. Any other exit
  2 from `BATCH` still stops the run.

`genes.tsv` lists every gene of the samplesheet as `packaged`, `nothing to read` or `failed`, with the process that failed,
whether it was `content` (exit 1) or `infrastructure`, and the task's work folder (see [the output](output.md)). A run that
stops during `PACKAGE` or `REPORT` can list as `failed` a gene whose package was already published, because a gene is
`packaged` only once its `REPORT` has finished; a `-resume` runs the tasks that did not finish (that case is not covered by
a test).

### Failure records and `--outdir`

`conf/base.config` writes the failure record, `pipeline_info/failed_tasks.tsv`, through `java.io.File` under
`params.outdir`, so `--outdir` must be a local path: a remote one (`s3://`, `gs://`) is **not supported**.

## `-resume` and the answer cache

`-resume` reuses the tasks whose inputs are identical, contents included. The atlas is read by path, so Nextflow cannot see
it change: `BASE` (which reads the digests of a gene's three mutable files) therefore always runs again on a resume, and its
digest is part of every later task's inputs. If the atlas changed under a gene, every task of that gene runs again, from
`BASE` on, and the new package records the new base; if it did not, nothing but `BASE` runs again (`tests/resume.nf.test`
covers both cases).

The model **answer cache** is separate from Nextflow's cache: validated answers are kept in `--answer_cache` (default
`<outdir>/answer-cache`), keyed by input, and a later run, resumed or not, reuses them without calling the model. The
`CLUSTER_ASK` route does not use it.

## Running the pipeline

The typical command for running the pipeline is as follows:

```bash
nextflow run chd-atlas/literature-pipeline -r <release> -profile singularity \
   --input samplesheet.csv --atlas <atlas checkout> --site_config site.yaml \
   --reviewer "<name>" --outdir <OUTDIR>
```

Note that the pipeline will create the following files in your working directory:

```bash
work                # Directory containing the nextflow working files
<OUTDIR>            # Finished results in specified location (defined with --outdir)
.nextflow_log       # Log file from Nextflow
# Other nextflow hidden files, eg. history of pipeline runs and old logs.
```

If you wish to repeatedly use the same parameters for multiple runs, rather than specifying each flag in the command, you
can specify these in a params file: `-params-file <file>`, in `yaml` or `json`.

> [!WARNING]
> Do not use `-c <file>` to specify parameters as this will result in errors. Custom config files specified with `-c` must only be used for [tuning process resource specifications](https://nf-co.re/docs/running/run-pipelines#configuring-pipelines), other infrastructural tweaks (such as output directories), or module arguments (args).

```yaml title="params.yaml"
input: './samplesheet.csv'
atlas: '<atlas checkout>'
site_config: '<site.yaml>'
reviewer: '<name>'
outdir: './results/'
```

### Updating the pipeline

When you run the above command, Nextflow automatically pulls the pipeline code from GitHub and stores it as a cached version. When running the pipeline after this, it will always use the cached version if available - even if the pipeline has been updated since. To make sure that you're running the latest version of the pipeline, make sure that you regularly update the cached version of the pipeline:

```bash
nextflow pull chd-atlas/literature-pipeline
```

### Reproducibility

Specify the pipeline version with `-r` (one hyphen), for example `-r <release>`, so that a specific version of the pipeline
code is used. The [releases page](https://github.com/chd-atlas/literature-pipeline/releases) lists the versions. Do not put
cluster-specific paths or institutional profiles in a parameter file you share.

## Core Nextflow arguments

> [!NOTE]
> These options are part of Nextflow and use a _single_ hyphen (pipeline parameters use a double-hyphen)

### `-profile`

Use this parameter to choose a configuration profile. The pipeline also loads the configuration of every institution in
[nf-core/configs](https://github.com/nf-core/configs) when it runs (from `params.custom_config_base`), so your institution's
profile name works if it is listed there. Several profiles can be loaded, for example `-profile test,singularity`; they are
loaded in sequence, so later profiles overwrite earlier ones.

If `-profile` is not specified, the pipeline runs locally and expects `chd-curator` on the `PATH`.

- `test`: GATA4 from search to a package, offline, on the synthetic data in `tests/data/e2e` (see [The test profile](#the-test-profile)). Needs `--reviewer`, `--outdir` and the environment variable `CHD_ATLAS_ROOT`.
- `singularity`, `apptainer`: see [Container profiles](#container-profiles).
- `docker`, `podman`, `shifter`, `charliecloud`, `wave`: the template's generic profiles; not run with this pipeline.

### `-resume`

See [`-resume` and the answer cache](#-resume-and-the-answer-cache). You can also supply a run name to resume a specific
run: `-resume [run-name]`; `nextflow log` lists previous run names.

### `-c`

Specify the path to a specific config file (this is a core Nextflow command). See the [nf-core website documentation](https://nf-co.re/usage/configuration) for more information.

## Custom configuration

### Resource requests

Each process has a default set of requirements for CPUs, memory and time, from `conf/base.config`. A process whose job exits
with one of the retried codes (104, 130-145, 175-177) is resubmitted once. To change the requests, see the nf-core pages on
[customising process resources](https://nf-co.re/docs/running/configuration/nextflow-for-your-system#customize-process-resources).

Two process settings are part of the pipeline: `PLACE` runs one task at a time (`maxForks 1`, because VariantValidator
answers one request a second), and each model process runs at most `--max_model_tasks` tasks at once. A `claude_code` role
must stay on the local executor.

## Running in the background

Nextflow handles job submissions and supervises the running jobs. The Nextflow process must run until the pipeline is finished.

The Nextflow `-bg` flag launches Nextflow in the background, detached from your terminal so that the workflow does not stop if you log out of your session. The logs are saved to a file.

Alternatively, you can use `screen` / `tmux` or similar tool to create a detached session which you can log back into at a later time.
Some HPC setups also allow you to run nextflow within a cluster job submitted your job scheduler (from where it submits more jobs).

## Nextflow memory requirements

In some cases, the Nextflow Java virtual machines can start to request a large amount of memory.
We recommend adding the following line to your environment to limit this (typically in `~/.bashrc` or `~./bash_profile`):

```bash
NXF_OPTS='-Xms1g -Xmx4g'
```
