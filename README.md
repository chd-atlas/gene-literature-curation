# chd-atlas/gene-literature-curation

[![CI](https://github.com/chd-atlas/gene-literature-curation/actions/workflows/ci.yml/badge.svg)](https://github.com/chd-atlas/gene-literature-curation/actions/workflows/ci.yml)
[![Run nf-test](https://github.com/chd-atlas/gene-literature-curation/actions/workflows/nf-test.yml/badge.svg)](https://github.com/chd-atlas/gene-literature-curation/actions/workflows/nf-test.yml)
[![nf-core linting](https://github.com/chd-atlas/gene-literature-curation/actions/workflows/linting.yml/badge.svg)](https://github.com/chd-atlas/gene-literature-curation/actions/workflows/linting.yml)
[![Nextflow](https://img.shields.io/badge/version-%E2%89%A525.10.4-green?style=flat&logo=nextflow&logoColor=white&color=%230DC09D&link=https%3A%2F%2Fnextflow.io)](https://www.nextflow.io/)
[![nf-core template version](https://img.shields.io/badge/nf--core_template-4.2.2-green?style=flat&logo=nfcore&logoColor=white&color=%2324B064&link=https%3A%2F%2Fnf-co.re)](https://github.com/nf-core/tools/releases/tag/4.2.2)

## Introduction

**chd-atlas/gene-literature-curation** takes a gene from a PubMed search to a curation proposal for the
[CHD atlas](https://github.com/chd-atlas/chd-atlas.github.io). For each gene of a samplesheet it searches PubMed,
triages the hits, has two independent readers extract the findings of the included papers, compares the two readings,
sends the findings the readers differ on, or that only one of them reported, to a judge, assembles the literature file,
places the variants, checks the quotes and writes a review page and a proposal package. A language model proposes; a named human approves. The pipeline
writes nothing to the atlas: the package is integrated on the atlas side with `chd-curator integrate`, then reviewed and
applied there with the atlas's own commands. It drives the [`chd-curator`](https://github.com/chd-atlas/curator)
command line, one process per step, and only reads the atlas checkout it is given.

```text
gene
 |
 v
PREFLIGHT --> BASE            (the run stops here if the atlas or the site config refuses)
 |
 v
SEARCH > TRIAGE_REQUESTS > TRIAGE_SCREEN > TRIAGE_COMBINE > TRIAGE_CHECK > TRIAGE_COMBINE > TRIAGE_APPLY
          LLAMA_ASK or CLUSTER_ASK replace TRIAGE_SCREEN on a local-model route;
          TRIAGE_CHECK and the combine run once more when the first round leaves a hit unanswered
          (an error row) or a class escalated; every round's files are published under <GENE>/triage/
 |
 v
TEXTS > BATCH ----------------> every triaged hit is excluded (or already cited): the gene leaves the run
 |        |                     here as "nothing to read"; its triage decisions are published, no package
 |        +-- one task per batch --+--> EXTRACT      (first reader)
 |                                 +--> BLIND_READ   (second reader, blind to the first)
 v
MERGE > COMPARE --------------> the readers agree on every finding: no judge row, JUDGE is skipped
 |        +-- one task per judge row --> JUDGE
 v
ASSEMBLE > PLACE > CHECKS > PAGE > PACKAGE > REPORT
                                      |         |
                                      +---------+--> <outdir>/<GENE>/  proposal/ run/ texts/ review.html
                                                     package.json report.json report.md, with the triage record
                                                     and base.json that the earlier steps publish there
PREFLIGHT, the start-up checks and the end of the run write <outdir>/pipeline_info/ (preflight.json;
curator_version.txt once the checks pass; genes.tsv) beside Nextflow's reports.
```

Every gene runs through this chain on its own, with one exception: PACKAGE waits until every gene of the run has finished
all its model tasks (its answers are grouped across genes first), so no package appears before the run's last model task
ends. By that grouping (read from `subworkflows/local/finish/main.nf`; one case is measured, a `COMPARE` exit 2 that leaves neither gene packaged, and the rest are not covered by a test), a run that stops before then
publishes no package at all, and `-resume` recovers (see [docs/usage.md](docs/usage.md#when-a-gene-does-not-finish)). A gene whose task exits 1 or 75 is dropped (a `REPORT` that fails after its gene was packaged excepted) and the run goes on with the
others, and a run in which a gene failed then exits 1 (its last task, `RUN_STATUS`, fails it); a task that exits 2 stops
the run (see [docs/usage.md](docs/usage.md#when-a-gene-does-not-finish) for what each status can mean: a curator-side
outage (PubMed, VariantValidator, or an `ask` run without `--allow-errors` (the readers and the judge) whose every failed request was an exhausted transient error) exits 75, as does a cluster or ssh failure or a local server that does not become healthy; a triage-check outage still ends as `TRIAGE_APPLY`'s exit 1; and a content refusal in
`merge` or `assemble` 2).

## Steps

Every process below is a module under `modules/local/`. The table is checked against those modules in CI
(`bin/check_step_table.py`), so the documentation cannot drift from the labels that run.

- **Tier** is the kind of work: code, code that reads an outside service, or a model role. The check compares its
  class, which the labels give: `tier_capable` is `Capable model`; `tier_local`, `local_model_big` and `cluster_ssh`
  are `Local model`; the `network` label with no tier label is a cell that starts with `Code + fetch` (the
  parenthesis naming the services is prose and is not compared); no tier label and no network is `Code`.
- **Tier label** is every Nextflow `label` the process declares except `process_single` (the resource label all of
  them carry but `CLUSTER_ASK` and `RUN_STATUS`, which set their own) and `network`; `-` means none.
- **network** is `yes` when the process carries the `network` label, which marks the processes that fetch from an
  outside service (PubMed, Europe PMC, OpenAlex, VariantValidator, publishers' pages). The model processes also reach
  their backend, and `CLUSTER_ASK` reaches the cluster over ssh; neither carries the label.

The check compares four columns, per process: **Process**, the class of **Tier**, **Tier label** and **network**.

<!-- steps:start -->

| Process           | Tier                                     | Tier label        | network | What it does                                                                                                                                                                       |
| ----------------- | ---------------------------------------- | ----------------- | ------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `PREFLIGHT`       | Code                                     | -                 | no      | checks the site configuration, that `claude` runs when a role maps to it, and the genes against the atlas before anything starts; a refusal stops the run                          |
| `BASE`            | Code                                     | -                 | no      | records the atlas's base digests, its commit and the texts digested                                                                                                                |
| `SEARCH`          | Code + fetch (PubMed)                    | -                 | yes     | the gene's hits                                                                                                                                                                    |
| `TRIAGE_REQUESTS` | Code + fetch (PubMed)                    | -                 | yes     | one request per pending hit, from PubMed's record of it                                                                                                                            |
| `TRIAGE_SCREEN`   | Local model                              | `tier_local`      | no      | include, or exclude with a reason, for every hit (shadowed until the screen qualifies)                                                                                             |
| `LLAMA_ASK`       | Local model                              | `local_model_big` | no      | the screen's role on a local model server, in place of `TRIAGE_SCREEN`                                                                                                             |
| `CLUSTER_ASK`     | Local model                              | `cluster_ssh`     | no      | the screen's role on a cluster over ssh, in place of `TRIAGE_SCREEN`                                                                                                               |
| `TRIAGE_CHECK`    | Capable model                            | `tier_capable`    | no      | in shadow (every real site today), every hit; otherwise the screen's exclusions in risky or escalated classes, the audit sample, thin hits and every hit the screen did not answer |
| `TRIAGE_COMBINE`  | Code                                     | -                 | no      | in shadow the check decides each hit; otherwise a hit is included if either step includes it                                                                                       |
| `TRIAGE_APPLY`    | Code                                     | -                 | no      | writes the decisions into the gene's literature file                                                                                                                               |
| `TEXTS`           | Code + fetch (Europe PMC, PMC, OpenAlex) | -                 | yes     | full texts and supplements                                                                                                                                                         |
| `BATCH`           | Code                                     | -                 | no      | batch manifests and each role's requests                                                                                                                                           |
| `EXTRACT`         | Capable model                            | `tier_capable`    | no      | one reader's findings, per batch                                                                                                                                                   |
| `BLIND_READ`      | Capable model                            | `tier_capable`    | no      | a second reader's findings, per batch, blind to the first                                                                                                                          |
| `MERGE`           | Code + fetch (PubMed)                    | -                 | yes     | gives the first reader's findings their ids and adds their publications (the second reader's are compared, not merged)                                                             |
| `COMPARE`         | Code                                     | -                 | no      | compares the two readings; writes the judge's requests for the findings that differ or that only one reader reported                                                               |
| `JUDGE`           | Capable model                            | `tier_capable`    | no      | settles the findings the readers differ on or that only one of them reported                                                                                                       |
| `ASSEMBLE`        | Code                                     | -                 | no      | applies the judges' findings and the notation rules to the gene's literature file                                                                                                  |
| `PLACE`           | Code + fetch (VariantValidator)          | -                 | yes     | normalises variants, one task at a time                                                                                                                                            |
| `CHECKS`          | Code                                     | -                 | no      | checks the quotes and runs the validators                                                                                                                                          |
| `PAGE`            | Code                                     | -                 | no      | the review page                                                                                                                                                                    |
| `PACKAGE`         | Code                                     | -                 | no      | the proposal package                                                                                                                                                               |
| `REPORT`          | Code                                     | -                 | no      | the run report: per process, what ran and what it cost                                                                                                                             |
| `RUN_STATUS`      | Code                                     | -                 | no      | runs only when a samplesheet gene ended `failed`, once every gene's path has ended: exits 1 with the message naming them, so the run fails                                         |

<!-- steps:end -->

## Usage

> [!NOTE]
> If you are new to Nextflow and nf-core, please refer to [this page](https://nf-co.re/docs/get_started/environment_setup/overview) on how to set-up Nextflow. Make sure to [test your setup](https://nf-co.re/docs/get_started/run-your-first-pipeline) with `-profile test` before running the workflow on actual data.

The full reference is [docs/usage.md](docs/usage.md); the files a run writes are described in
[docs/output.md](docs/output.md).

> [!NOTE]
> **Nextflow versions.** The manifest asks for Nextflow `!>=25.10.4`. The tests and the end-to-end runs were measured on
> 25.10.4, the version CI pins; no run of the pipeline was measured on another version. The code and the config are
> clean under Nextflow's strict syntax (`nextflow lint .`: 0 errors, 0 warnings) and the config parses
> (`nextflow config -o json .`), both measured on 25.10.4 and on 26.10.7 (the latest stable release when this was
> written), and `nf-core pipelines lint` (nf-core tools 4.2.2) passes on both (289 passed, 30 warnings, 0 failed on each, measured 2026-12-02 on the tree of the commit that wrote this).

> [!IMPORTANT]
> **What passes start-up today, for a site with real models: a native run under the local executor, with no container engine.** The register that
> curator v0.1.6.11 ships (`src/chd_curator/workflow/qualification.yaml`) holds no `pass` entry for any role. For the four
> capable roles (`triage-check`, `extract`, `blind-read`, `judge`) it holds only `reference` entries, all for `claude_code`
> models, and the pipeline refuses, at start, a `claude_code` role under a container engine or under any executor but
> `local`. The triage screen has only `fail` entries, so it always runs shadowed. So a site that wants real models in the
> capable roles runs `claude_code` natively on one machine; **every container (`-profile singularity|apptainer`) and
> scheduler (`slurm`, ...) command in these pages is for a site whose capable roles hold `pass` entries, and none does
> today.** What has run: the test profile on synthetic data, a replay of a real gene from its recorded answers, and one cluster job in which a CPU model answered the shadowed triage screen (both are described in [docs/usage.md](docs/usage.md)). No capable role has run on a live model.

### Quick start

Three steps: install the tools, write and check one private site file, run.

1. **Install the tools.**
   [Nextflow](https://www.nextflow.io/) 25.10.4 (the version every run here used; none was measured on a later one); conda (Miniforge or Miniconda), which `-profile conda` uses to build
   the environment; [uv](https://docs.astral.sh/uv/), which step 2 uses; an atlas checkout with its `.venv` built (the pipeline
   reads it and never writes it); and [Claude Code](https://claude.com/claude-code), logged in once, if any role of your site
   file maps to `claude_code`. A site with no such role needs no Claude Code (a site written by `site-init` always maps four roles to
   `claude_code`). The run asks `claude --version` only when a role maps to it and the tasks run natively on the local
   executor (under a container engine or a scheduler the run is refused by name instead, because `claude_code` cannot run
   there). When `claude` does not answer, the run stops: `PREFLIGHT` exits 2, `nextflow run` exits 1, and the message carries
   the last line `claude` printed.
2. **Write the site file and check it.** One private file holds who you are, where the atlas and the results are, and which
   model fills each role. Install curator at the tag the pipeline pins, ask for the file, then check it:

   ```bash
   uv tool install "git+https://github.com/chd-atlas/curator@v0.1.6.11"
   chd-curator site-init
   chd-curator check-setup --fix
   ```

   On a machine with no cluster, run `chd-curator site-init --no-cluster`: without the flag `site-init` asks the cluster
   questions (off a terminal it exits 2 with `--cluster-host is required`).

   `site-init` asks for what it needs and writes `~/.config/chd-curator/site.yaml` (mode 600; it never overwrites a file).
   `check-setup` checks the file, each role, `claude`, the atlas and the results folder, and, when the file has a `cluster:`
   section, the cluster over ssh; `--fix` offers the one repair it can make, installing curator on the cluster. Keep the
   laptop's curator at the tag the pipeline pins (`@v0.1.6.11` here): the run refuses a cluster whose curator differs. The
   roles, and what the file may hold, are in
   [curator's README](https://github.com/chd-atlas/curator/blob/v0.1.6.11/README.md#site-config).

3. **Run one gene.** The gene must be published in the atlas; the reviewer, the atlas and the results folder come from the
   site file:

   ```bash
   nextflow run chd-atlas/gene-literature-curation -r dev -profile conda --gene <SYMBOL>
   ```

   A site file with a `cluster:` section runs the triage screen as a cluster job with this same command (`--screen_route`
   defaults to `cluster` then, and to `ask` for a site with no `cluster:` section; a flag wins). Every screen entry curator
   v0.1.6.11 offers is a local llama.cpp model with no `base_url`, so a site with no cluster needs a server it runs itself
   (`settings.base_url` on its `triage-screen` role, which `site-init` does not write); without one the run is refused at
   start, naming the fixes, instead of stopping at `TRIAGE_SCREEN` after the search.

   `-r dev` is the development branch; a tagged release will replace it once the first real run is done. The first run
   builds the curator environment (see [Conda](docs/usage.md#container-profiles)). The package lands in
   `<results>/<SYMBOL>/<SYMBOL>/`, in a run folder of its own: `<results>/<SYMBOL>/` holds the run's records
   (`pipeline_info/`, the answer cache) beside it, so a second gene never overwrites the first one's. This command was not
   run as written (see the note above: no capable role has run on a live model); what was run is the test profile with conda,
   `-profile test,conda` ([docs/usage.md](docs/usage.md#container-profiles) has the measurement; step 5 below is the same test without conda).

#### The same run in its parts

The rest of this section is the same run in its parts, for a reader who wants each one. To run one gene, `--gene <SYMBOL>`
replaces the samplesheet of step 1.

1. **Prepare a samplesheet** with one gene (more than one gene is refused at start unless `--allow_multi_gene_runs` is set:
   the packages of one run share one base, so once the first is integrated and has changed the shared files
   (`curation/publications.yaml`, `curation/.id_registry.yaml`) `chd-curator integrate` refuses the others, and
   each gene should be a run of its own). The only required column is `gene`:

   ```csv
   gene
   MMP21
   ```

   The optional columns are `mode`, `start_at`, `state` and `study_types`. `study_types` names the study type of a
   paper the readers left without one (`PMID:<n>=<StudyType>`, several joined by `;`), which `MERGE` otherwise stops
   on; with `--gene`, pass `--study_types`. `mode` takes one value, `new`. `start_at` is `search` (the
   default) or `batch`; `batch` also needs a `state` folder and `--run_id` naming its run folder, and works only for a gene the atlas
   does not hold yet (the state is checked against the atlas's base at start, and a state for any other gene is refused at
   start: run that gene from `search`; see [docs/usage.md](docs/usage.md#samplesheet-input)).
   `mode: backfill` is refused at start because curator's
   `assemble` needs `--verifier` for a backfill and the pipeline has no source for that name; `mode: reread` is
   refused because curator's `batch` cannot plan a reread yet; `start_at: judge` is not available because fix rounds
   are not part of this pipeline.

2. **Write a site config**, the YAML that says which backend answers each of the five model roles
   (`triage-screen`, `triage-check`, `extract`, `blind-read`, `judge`). Keep it outside every repository and never
   commit it. It names, but never holds, the environment variable of a key (`key_env`). `chd-curator site-init` writes it
   (see the Quick start), and the run reads it from `~/.config/chd-curator/site.yaml`, or from `$CHD_CURATOR_SITE`, or from
   the file `--site_config` names. See [docs/usage.md](docs/usage.md#the-site-file).

3. **Store the one secret the site's `key_env` names**, as a Nextflow secret, never in a file or a parameter. The
   pipeline accepts two names, `ANTHROPIC_API_KEY` and `LLM_KEY`:

   ```bash
   nextflow secrets set LLM_KEY <value>
   ```

   A site whose roles all run on `claude_code` names no key and needs no secret. A secret on the command line of
   `nextflow secrets set` stays in your shell history, and Nextflow keeps the store as the file `$NXF_HOME/secrets/store.json`. How a secret reaches a task under a scheduler
   executor was not measured: only the local executor was.

4. **Run the pipeline** against an atlas checkout, which it only reads. This command is for a site whose capable roles
   hold `pass` entries (none does today, see above), and it was not run: no release exists to give to `-r`, and the one
   container run measured stopped at `TRIAGE_APPLY`, as the same inputs do natively (see [Container profiles](docs/usage.md#container-profiles)). Without `-profile`, it is
   a native run, which is the form that passes start-up today.

   ```bash
   nextflow run chd-atlas/gene-literature-curation -r <release> \
      -profile <singularity|apptainer|your institution's profile> \
      --input samplesheet.csv \
      --atlas <atlas checkout> \
      --site_config <site.yaml> \
      --reviewer "<the name the review page shows>" \
      --outdir <OUTDIR>
   ```

   Every flag after the profile is given in full here; the site file gives a default for `--atlas`, `--outdir`,
   `--reviewer` and `--screen_route` (and `--site_config` defaults to the site file's own path), so the Quick start's one
   command needs none of them. A samplesheet run has no single gene to name its folder after, so it needs `--outdir`: the
   run is refused at start without it.

   `-r <release>` pins the pipeline version (the manifest's `defaultBranch` is `dev`). `--reviewer` has no default of its own: it comes from the site file, and with neither the run is refused, because the review page names who reviews it, never a
   guess. Give parameters on the command line or in a `-params-file`, not in a `-c` config file. The one container run measured
   (Docker, in CI) stopped at `TRIAGE_APPLY`, as the same inputs do natively, and container runs are not supported; they
   need the two images to be pullable; see [Container profiles](docs/usage.md#container-profiles).

5. **Try it first with `-profile test`.** It runs one gene (GATA4) from search to a package, natively, on synthetic data,
   with no network request from any task (the launcher itself may fetch nf-core/configs and the nf-schema plugin unless
   `NXF_OFFLINE` is set and the plugin cached): HTTP is answered from a recorded cassette, and every model role runs on the scripted fake backend of
   `tests/data/e2e/site/shadow.GATA4.yaml`. It needs `chd-curator` on the `PATH` and `CHD_ATLAS_ROOT` naming an atlas
   checkout at the commit `tests/data/e2e/atlas-commit` pins. The site names no key, and a run with no Nextflow secret defined completed normally, so it needs no secret.
   The profile takes no value from your own site file (`--reviewer`, `--outdir` and the cluster values are reset; the file is still parsed): give
   both flags, so a test run writes only where you say.

   ```bash
   # from a checkout of this repository (the measured form: 27 tasks, 2 m 5 s)
   CHD_ATLAS_ROOT=<atlas checkout> nextflow run . -profile test --reviewer "<name>" --outdir <OUTDIR>
   ```

   The remote form, `nextflow run chd-atlas/gene-literature-curation -r <revision> -profile test ...`, fetches that revision from
   GitHub; it was not run.
   Without `CHD_ATLAS_ROOT` the run stops at start with `Missing required parameter(s): atlas`.

What a run leaves for each gene is a proposal package under `<OUTDIR>/<GENE>/` (with `--gene` and no `--outdir`, `<OUTDIR>` is `<results>/<SYMBOL>`). A gene whose every triaged hit is
excluded (or whose included papers are all already cited) finishes as `nothing to read` instead: its triage decisions are published under `<OUTDIR>/<GENE>/`, and it
gets no package and no review page (its `<GENE>/triage/` record is published). Its row in `<OUTDIR>/pipeline_info/genes.tsv` says so.

## Running at EBI

The EBI partner's answers (2026-11-28) were: Slurm; Singularity, with Apptainer supported too; internet on the compute
nodes; and a gateway serving Gemini and DeepSeek behind one endpoint and one token. This is how each maps onto the
pipeline. **None of it can run today.** A run at EBI would need the four capable roles (`triage-check`, `extract`,
`blind-read`, `judge`) on gateway models, and curator's register holds no `pass` entry for any model in any role, so the
pipeline refuses such a site at start; the partner's answers do not mention Claude Code, the only model with a `reference`
entry for those roles, and it cannot run under Slurm or in a container here in any case. Read the bullets below as what
each answer maps to once the capable roles hold `pass` entries, which a model earns by passing curator's qualification test.

- **Scheduler.** The pipeline commits no scheduler profile. Use your institution's nf-core profile, which Nextflow
  loads from [nf-core/configs](https://github.com/nf-core/configs) at run time (`params.custom_config_base`), so the
  executor and queue settings come from there and not from this repository.
- **Containers.** `-profile singularity` or `-profile apptainer`. Both bind the atlas read-only and the answer cache
  read-write. The images are pinned by digest and pulled from GHCR. The packages are public (measured 2026-11-28T15:16:52Z,
  with no credentials: an anonymous token was granted and the v0.1.1 manifests answered HTTP 200 at the digests pinned then; the v0.1.2 manifests answered HTTP 200 by digest to an anonymous token, 2026-11-30; a manifest HEAD of `:v0.1.3` answered HTTP 200 for each image with a `docker-content-digest` equal to the pinned digest, 2026-12-01; a manifest read, not a layer pull), but
  the one container run measured (CI, Docker, at commit c0f551f) used the test's own site, `tests/data/site/fake.yaml`, which
  scripts no answers. It ran PREFLIGHT through the last triage combine in containers, then stopped at `TRIAGE_APPLY` (exit 1:
  every hit still awaited the check), exactly as the same inputs stop natively. No container has run past triage, so container
  runs stay unsupported. See [Container profiles](docs/usage.md#container-profiles).
- **Internet.** The processes labelled `network` (`SEARCH`, `TRIAGE_REQUESTS`, `TEXTS`, `MERGE`, `PLACE`) reach
  PubMed, Europe PMC, OpenAlex, VariantValidator and, for `TEXTS`, the DOI resolver and the publishers' own pages
  (supplements), so the node they run on needs outbound access. The model processes need access to their backend (the
  gateway), and `CLUSTER_ASK` to the cluster over ssh, though they carry no label.
- **The gateway.** Declare it as an `openai_compat` backend in the site YAML, with the gateway's token as the Nextflow
  secret `LLM_KEY` (`key_env: LLM_KEY`), its base URL as `settings.base_url` (`<gateway base URL>`) and the model id
  it accepts as `model` (`<model id the gateway accepts>`). A complete example is in
  [docs/usage.md](docs/usage.md#an-ebi-gateway-example).
- **A gateway model must be qualified for its role.** As curator says it: "A model may fill a role only if
  `src/chd_curator/workflow/qualification.yaml` records it as `pass` or `reference` for that role; `fail` and absent
  are refused." Only `triage-screen` may be shadowed (`--shadow-role triage-screen`); in shadow the check decides every
  hit, and the pipeline shadows the screen for you under `--triage_shadow auto` when its model is not qualified. A
  gateway model in any other role is refused at start (exit 2) until it holds a `pass` entry.

## Credits

chd-atlas/gene-literature-curation was originally written by chd-atlas, the project's maintainers (the `manifest` of
`nextflow.config` records no individual contributors), and is licensed under Apache-2.0 (see `LICENSE`).

The layout of this documentation (README, `docs/usage.md`, `docs/output.md`) follows
[bigbio/sdrf-agentic-annotator](https://github.com/bigbio/sdrf-agentic-annotator) (MIT, Copyright Jonas Scheid), whose
structure an EBI reader will know. The text is this pipeline's own.

The pipeline follows nf-core guidelines and is built on the nf-core pipeline template (4.2.2); it is not an nf-core
pipeline.

## Contributions and support

If you would like to contribute to this pipeline, please see the [contributing guidelines](docs/CONTRIBUTING.md). For a
problem or a question, open an issue at <https://github.com/chd-atlas/gene-literature-curation/issues>.

## Citations

The tools and services the pipeline uses are listed in [CITATIONS.md](CITATIONS.md): Nextflow, nf-core, nf-schema,
nf-test, and the services its processes call (PubMed E-utilities, Europe PMC, OpenAlex, VariantValidator).

This pipeline uses code and infrastructure developed and maintained by the [nf-core](https://nf-co.re) community, reused here under the [MIT license](https://github.com/nf-core/tools/blob/main/LICENSE); this pipeline is licensed under Apache-2.0.

> **The nf-core framework for community-curated bioinformatics pipelines.**
>
> Philip Ewels, Alexander Peltzer, Sven Fillinger, Harshil Patel, Johannes Alneberg, Andreas Wilm, Maxime Ulysse Garcia, Paolo Di Tommaso & Sven Nahnsen.
>
> _Nat Biotechnol._ 2020 Feb 13. doi: [10.1038/s41587-020-0439-x](https://dx.doi.org/10.1038/s41587-020-0439-x).
