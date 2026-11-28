# chd-atlas/literature-pipeline: Usage

> _Documentation of pipeline parameters is generated automatically from the pipeline schema and can no longer be found in markdown files._

## Introduction

The pipeline takes each gene of a samplesheet from a PubMed search to a **proposal package**: the gene's literature file
as the pipeline would write it, the run's evidence, the texts it read, a review page and a report. It writes nothing to
the atlas; a curator reviews the page and, on approval, integrates the package with `chd-curator integrate`.

## Samplesheet input

One row per gene, comma-separated, with a header row (`assets/schema_input.json` is the definition):

```csv title="samplesheet.csv"
gene
GATA4
NKX2-5
```

| Column     | Description                                                                                                                                  |
| ---------- | -------------------------------------------------------------------------------------------------------------------------------------------- |
| `gene`     | The gene symbol as typed (approved, alias or previous). Required. Two rows that name one gene are refused.                                    |
| `mode`     | `new` (the default and the only value). `backfill` is not available: `assemble` needs `--verifier` for a backfill (its blind pass records no `extracted_by`) and the pipeline has no source for that name yet; a row that asks for it is refused at start. `reread` is not available either. |
| `start_at` | `search` (default) or `batch`. `batch` takes a state folder and starts at the reading batches. `judge` is not available: fix rounds are not part of this pipeline yet. |
| `state`    | With `start_at: batch`: a folder `chd-curator export-state` wrote, holding the gene's texts and its one run folder.                           |

An [example samplesheet](../assets/samplesheet.csv) has been provided with the pipeline.

## Parameters a run needs

`--input`, `--outdir`, `--atlas` (an atlas checkout; it is only read), `--site_config` (the site YAML that maps the five model
roles to backends) and `--reviewer`, the name the review page shows as its reviewer. `--reviewer` has no default: the page names
who reviews it, never a guess.

## The test profile

`-profile test` runs GATA4 from search to a package with no network and no model: HTTP is answered from the recorded
cassette in `tests/data/e2e/cassette`, every model role runs on the scripted fake backend of
`tests/data/e2e/site/shadow.GATA4.yaml`, and the atlas is the checkout named by the environment variable `CHD_ATLAS_ROOT`
(at the pin `tests/data/e2e/README.md` names). The data is synthetic. `chd-curator` must be on the `PATH` for a native run.

```bash
CHD_ATLAS_ROOT=<atlas> nextflow run chd-atlas/literature-pipeline -profile test --reviewer <name> --outdir <OUTDIR>
```

A site holds one gene's scripted answers, so the profile runs one gene; `tests/data/e2e/README.md` lists the other scenarios.

## When a gene fails

A curator command exits 1 when the gene's content is at fault (a refused answer, a missing text, a validator error), 2 for a
usage or configuration problem (an unqualified model, a bad argument), and anything else is the machine's.

- **Exit 1** ends that gene only. Its tasks stop, the other genes go on, and the run finishes. The failure is named in the
  log and in `<outdir>/pipeline_info/genes.tsv`.
- **Exit 2** stops the whole run, with one exception: a gene whose triaged hits are all excluded has no paper to read, and curator's `batch` says so with exit 2 and the line `error: <GENE>: no paper to read`. That gene is finished as `nothing to read` (no package; its triage decisions are published under `<outdir>/<GENE>/`) and the run goes on.
- The codes nf-core retries (out of memory, killed by a signal) are retried once; if the retry fails, the run stops.
- Any other exit stops the run.

`genes.tsv` lists every gene of the samplesheet as `packaged`, `nothing to read` or `failed`, with the process that failed, whether it was
`content` (exit 1) or `infrastructure`, and the task's work folder (see [the output](output.md)).

## Keys

A model role whose backend needs a key names an environment variable in the site YAML (`key_env`); the pipeline supports two names, `ANTHROPIC_API_KEY` and `LLM_KEY`, and refuses any other at start. Define the one you use as a Nextflow secret, never in a file, a parameter or the environment:

```bash
nextflow secrets set ANTHROPIC_API_KEY <value>
nextflow secrets set LLM_KEY <value>
```

Only the model process of a role whose backend names a key receives that secret (a task sees the one variable, nothing else); the code processes receive none. The run is refused before any gene is worked on when a key a role names is not a defined secret. A role mapped to `claude_code` needs no key but must run under the local executor and outside any container engine; the run is refused at start otherwise, naming the role.

## Running the pipeline

The typical command for running the pipeline is as follows:

```bash
nextflow run chd-atlas/literature-pipeline --input ./samplesheet.csv --outdir ./results  -profile docker
```

This will launch the pipeline with the `docker` configuration profile. See below for more information about profiles.

Note that the pipeline will create the following files in your working directory:

```bash
work                # Directory containing the nextflow working files
<OUTDIR>            # Finished results in specified location (defined with --outdir)
.nextflow_log       # Log file from Nextflow
# Other nextflow hidden files, eg. history of pipeline runs and old logs.
```

If you wish to repeatedly use the same parameters for multiple runs, rather than specifying each flag in the command, you can specify these in a params file.

Pipeline settings can be provided in a `yaml` or `json` file via `-params-file <file>`.

> [!WARNING]
> Do not use `-c <file>` to specify parameters as this will result in errors. Custom config files specified with `-c` must only be used for [tuning process resource specifications](https://nf-co.re/docs/running/run-pipelines#configuring-pipelines), other infrastructural tweaks (such as output directories), or module arguments (args).

The above pipeline run specified with a params file in yaml format:

```bash
nextflow run chd-atlas/literature-pipeline -profile docker -params-file params.yaml
```

with:

```yaml title="params.yaml"
input: './samplesheet.csv'
outdir: './results/'
<...>
```

You can also generate such `YAML`/`JSON` files via [nf-core/launch](https://nf-co.re/launch).

### Updating the pipeline

When you run the above command, Nextflow automatically pulls the pipeline code from GitHub and stores it as a cached version. When running the pipeline after this, it will always use the cached version if available - even if the pipeline has been updated since. To make sure that you're running the latest version of the pipeline, make sure that you regularly update the cached version of the pipeline:

```bash
nextflow pull chd-atlas/literature-pipeline
```

### Reproducibility

It is a good idea to specify the pipeline version when running the pipeline on your data. This ensures that a specific version of the pipeline code and software are used when you run your pipeline. If you keep using the same tag, you'll be running the same version of the pipeline, even if there have been changes to the code since.

First, go to the [chd-atlas/literature-pipeline releases page](https://github.com/chd-atlas/literature-pipeline/releases) and find the latest pipeline version - numeric only (eg. `1.3.1`). Then specify this when running the pipeline with `-r` (one hyphen) - eg. `-r 1.3.1`. Of course, you can switch to another version by changing the number after the `-r` flag.

This version number will be logged in reports when you run the pipeline, so that you'll know what you used when you look back in the future.

To further assist in reproducibility, you can use share and reuse [parameter files](#running-the-pipeline) to repeat pipeline runs with the same settings without having to write out a command with every single parameter.

> [!TIP]
> If you wish to share such profile (such as upload as supplementary material for academic publications), make sure to NOT include cluster specific paths to files, nor institutional specific profiles.

## Core Nextflow arguments

> [!NOTE]
> These options are part of Nextflow and use a _single_ hyphen (pipeline parameters use a double-hyphen)

### `-profile`

Use this parameter to choose a configuration profile. Profiles can give configuration presets for different compute environments.

Several generic profiles are bundled with the pipeline which instruct the pipeline to use software packaged using different methods (Docker, Singularity, Podman, Shifter, Charliecloud, Apptainer, Conda) - see below.

> [!IMPORTANT]
> We highly recommend the use of Docker or Singularity containers for full pipeline reproducibility, however when this is not possible, Conda is also supported.

The pipeline also dynamically loads configurations from [https://github.com/nf-core/configs](https://github.com/nf-core/configs) when it runs, making multiple config profiles for various institutional clusters available at run time. For more information and to check if your system is supported, please see the [nf-core/configs documentation](https://github.com/nf-core/configs#documentation).

Note that multiple profiles can be loaded, for example: `-profile test,docker` - the order of arguments is important!
They are loaded in sequence, so later profiles can overwrite earlier profiles.

If `-profile` is not specified, the pipeline will run locally and expect all software to be installed and available on the `PATH`. This is _not_ recommended, since it can lead to different results on different machines dependent on the computer environment.

- `test`
  - GATA4 from search to a package, offline, on the synthetic data in `tests/data/e2e` (see [The test profile](#the-test-profile))
  - Needs `--reviewer`, `--outdir` and the environment variable `CHD_ATLAS_ROOT`
- `docker`
  - A generic configuration profile to be used with [Docker](https://docker.com/)
- `singularity`
  - A generic configuration profile to be used with [Singularity](https://sylabs.io/docs/)
- `podman`
  - A generic configuration profile to be used with [Podman](https://podman.io/)
- `shifter`
  - A generic configuration profile to be used with [Shifter](https://nersc.gitlab.io/development/shifter/how-to-use/)
- `charliecloud`
  - A generic configuration profile to be used with [Charliecloud](https://charliecloud.io/)
- `apptainer`
  - A generic configuration profile to be used with [Apptainer](https://apptainer.org/)
- `wave`
  - A generic configuration profile to enable [Wave](https://seqera.io/wave/) containers. Use together with one of the above (requires Nextflow `24.03.0-edge` or later).
- `conda`
  - A generic configuration profile to be used with [Conda](https://conda.io/docs/). Please only use Conda as a last resort i.e. when it's not possible to run the pipeline with Docker, Singularity, Podman, Shifter, Charliecloud, or Apptainer.

### `-resume`

Specify this when restarting a pipeline. Nextflow will use cached results from any pipeline steps where the inputs are the same, continuing from where it got to previously. For input to be considered the same, not only the names must be identical but the files' contents as well. For more info about this parameter, see [this blog post](https://www.nextflow.io/blog/2019/demystifying-nextflow-resume.html).

You can also supply a run name to resume a specific run: `-resume [run-name]`. Use the `nextflow log` command to show previous run names.

The atlas is read by path, so Nextflow cannot see it change. BASE (which reads the digests of a gene's three mutable files)
therefore always runs again on a resume, and its digest is part of every later task's inputs: if the atlas changed under a gene,
every task of that gene runs again, from BASE on, and the new package records the new base; if it did not, nothing but BASE
runs again.

### `-c`

Specify the path to a specific config file (this is a core Nextflow command). See the [nf-core website documentation](https://nf-co.re/usage/configuration) for more information.

## Custom configuration

### Resource requests

Whilst the default requirements set within the pipeline will hopefully work for most people and with most input data, you may find that you want to customise the compute resources that the pipeline requests. Each step in the pipeline has a default set of requirements for number of CPUs, memory and time. For most of the pipeline steps, if the job exits with any of the error codes specified [here](https://github.com/nf-core/rnaseq/blob/4c27ef5610c87db00c3c5a3eed10b1d161abf575/conf/base.config#L18) it will automatically be resubmitted with higher resources request (2 x original, then 3 x original). If it still fails after the third attempt then the pipeline execution is stopped.

To change the resource requests, please see the [max resources](https://nf-co.re/docs/running/configuration/nextflow-for-your-system#set-max-resources) and [customise process resources](https://nf-co.re/docs/running/configuration/nextflow-for-your-system#customize-process-resources) section of the nf-core website.

### Custom Containers

In some cases, you may wish to change the container or conda environment used by a pipeline steps for a particular tool. By default, nf-core pipelines use containers and software from the [biocontainers](https://biocontainers.pro/) or [bioconda](https://bioconda.github.io/) projects. However, in some cases the pipeline specified version maybe out of date.

To use a different container from the default container or conda environment specified in a pipeline, please see the [updating tool versions](https://nf-co.re/docs/running/configuration/nextflow-for-your-system#update-tool-versions) section of the nf-core website.

### Custom Tool Arguments

A pipeline might not always support every possible argument or option of a particular tool used in pipeline. Fortunately, nf-core pipelines provide some freedom to users to insert additional parameters that the pipeline does not include by default.

To learn how to provide additional arguments to a particular tool of the pipeline, please see the [customising tool arguments](https://nf-co.re/docs/running/configuration/nextflow-for-your-system#modifying-tool-arguments) section of the nf-core website.

### nf-core/configs

In most cases, you will only need to create a custom config as a one-off but if you and others within your organisation are likely to be running nf-core pipelines regularly and need to use the same settings regularly it may be a good idea to request that your custom config file is uploaded to the `nf-core/configs` git repository. Before you do this please can you test that the config file works with your pipeline of choice using the `-c` parameter. You can then create a pull request to the `nf-core/configs` repository with the addition of your config file, associated documentation file (see examples in [`nf-core/configs/docs`](https://github.com/nf-core/configs/tree/master/docs)), and amending [`nfcore_custom.config`](https://github.com/nf-core/configs/blob/master/nfcore_custom.config) to include your custom profile.

See the main [Nextflow documentation](https://www.nextflow.io/docs/latest/config.html) for more information about creating your own configuration files.

If you have any questions or issues please send us a message on [Slack](https://nf-co.re/join/slack) on the [`#configs` channel](https://nfcore.slack.com/channels/configs).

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
