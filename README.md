# chd-atlas/literature-pipeline

[![CI](https://github.com/chd-atlas/literature-pipeline/actions/workflows/ci.yml/badge.svg)](https://github.com/chd-atlas/literature-pipeline/actions/workflows/ci.yml)
[![Run nf-test](https://github.com/chd-atlas/literature-pipeline/actions/workflows/nf-test.yml/badge.svg)](https://github.com/chd-atlas/literature-pipeline/actions/workflows/nf-test.yml)
[![nf-core linting](https://github.com/chd-atlas/literature-pipeline/actions/workflows/linting.yml/badge.svg)](https://github.com/chd-atlas/literature-pipeline/actions/workflows/linting.yml)
[![Nextflow](https://img.shields.io/badge/version-%E2%89%A525.10.4-green?style=flat&logo=nextflow&logoColor=white&color=%230DC09D&link=https%3A%2F%2Fnextflow.io)](https://www.nextflow.io/)
[![nf-core template version](https://img.shields.io/badge/nf--core_template-4.2.2-green?style=flat&logo=nfcore&logoColor=white&color=%2324B064&link=https%3A%2F%2Fnf-co.re)](https://github.com/nf-core/tools/releases/tag/4.2.2)

## Introduction

**chd-atlas/literature-pipeline** takes a gene from a PubMed search to a curation proposal for the
[CHD atlas](https://github.com/chd-atlas/chd-atlas.github.io). For each gene of a samplesheet it searches PubMed,
triages the hits, has two independent readers extract the findings of the included papers, compares the two readings,
sends only the findings that differ to a judge, assembles the literature file, places the variants, checks the quotes
and writes a review page and a proposal package. A language model proposes; a named human approves. The pipeline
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
SEARCH > TRIAGE_REQUESTS > TRIAGE_SCREEN > TRIAGE_COMBINE > TRIAGE_CHECK > TRIAGE_APPLY
          LLAMA_ASK or CLUSTER_ASK replace TRIAGE_SCREEN on a local-model route;
          TRIAGE_CHECK runs once more when the first round leaves a class escalated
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
                                      |          |
                                      |          +--> <outdir>/<GENE>/  proposal/ run/ texts/ review.html
                                      |               package.json base.json report.json report.md
                                      +--> <outdir>/pipeline_info/  genes.tsv preflight.json Nextflow reports
```

Every gene runs through this chain on its own. A gene that fails on its own content is dropped and the run goes on with
the others (see [docs/usage.md](docs/usage.md#when-a-gene-does-not-finish)).

## Steps

Every process below is a module under `modules/local/`. The table is checked against those modules in CI
(`bin/check_step_table.py`), so the documentation cannot drift from the labels that run.

- **Tier** is the kind of work: code, code that reads an outside service, or a model role. It is prose, and the
  check does **not** compare it.
- **Tier label** is every Nextflow `label` the process declares except `process_single` (the resource label all of
  them carry) and `network`; `-` means none.
- **network** is `yes` when the process carries the `network` label, which marks the processes that reach an outside
  service.

The check compares exactly three columns, per process: **Process**, **Tier label** and **network**.

<!-- steps:start -->
| Process | Tier | Tier label | network | What it does |
|---|---|---|---|---|
| `PREFLIGHT` | Code | - | no | checks the site configuration and the genes against the atlas before anything starts; a refusal stops the run |
| `BASE` | Code | - | no | records the atlas's base digests, its commit and the texts digested |
| `SEARCH` | Code + fetch (PubMed) | - | yes | the gene's hits |
| `TRIAGE_REQUESTS` | Code + fetch (PubMed) | - | yes | one request per pending hit, from PubMed's record of it |
| `TRIAGE_SCREEN` | Local model | `tier_local` | no | include, or exclude with a reason, for every hit (shadowed until the screen qualifies) |
| `LLAMA_ASK` | Local model | `local_model_big` | no | the screen's role on a local model server, in place of `TRIAGE_SCREEN` |
| `CLUSTER_ASK` | Local model | `cluster_ssh` | no | the screen's role on a cluster over ssh, in place of `TRIAGE_SCREEN` |
| `TRIAGE_CHECK` | Capable model | `tier_capable` | no | the screen's exclusions in risky classes, the audit sample, and every hit the screen did not answer |
| `TRIAGE_COMBINE` | Code | - | no | included if either step includes it |
| `TRIAGE_APPLY` | Code | - | no | writes the decisions into the gene's literature file |
| `TEXTS` | Code + fetch (Europe PMC, PMC, OpenAlex) | - | yes | full texts and supplements |
| `BATCH` | Code | - | no | batch manifests and each role's requests |
| `EXTRACT` | Capable model | `tier_capable` | no | one reader's findings, per batch |
| `BLIND_READ` | Capable model | `tier_capable` | no | a second reader's findings, per batch, blind to the first |
| `MERGE` | Code + fetch (PubMed) | - | yes | merges the two readers' findings |
| `COMPARE` | Code | - | no | compares them; writes the judge's requests for the findings that differ |
| `JUDGE` | Capable model | `tier_capable` | no | settles the findings that differ |
| `ASSEMBLE` | Code | - | no | applies the judges' findings and the notation rules to the gene's literature file |
| `PLACE` | Code + fetch (VariantValidator) | - | yes | normalises variants, one task at a time |
| `CHECKS` | Code | - | no | checks the quotes and runs the validators |
| `PAGE` | Code | - | no | the review page |
| `PACKAGE` | Code | - | no | the proposal package |
| `REPORT` | Code | - | no | the run report: per process, what ran and what it cost |
<!-- steps:end -->

## Usage

> [!NOTE]
> If you are new to Nextflow and nf-core, please refer to [this page](https://nf-co.re/docs/get_started/environment_setup/overview) on how to set-up Nextflow. Make sure to [test your setup](https://nf-co.re/docs/get_started/run-your-first-pipeline) with `-profile test` before running the workflow on actual data.

The full reference is [docs/usage.md](docs/usage.md); the files a run writes are described in
[docs/output.md](docs/output.md).

1. **Prepare a samplesheet**, one gene per row. The only required column is `gene`:

   ```csv
   gene
   MMP21
   ```

   The optional columns are `mode`, `start_at` and `state`. `mode` takes one value, `new`. `start_at` is `search` (the
   default) or `batch`; `batch` also needs a `state` folder. `mode: backfill` is refused at start because curator's
   `assemble` needs `--verifier` for a backfill and the pipeline has no source for that name; `mode: reread` is
   refused because curator's `batch` cannot plan a reread yet; `start_at: judge` is not available because fix rounds
   are not part of this pipeline.

2. **Write a site config**, the YAML that says which backend answers each of the five model roles
   (`triage-screen`, `triage-check`, `extract`, `blind-read`, `judge`). Keep it outside every repository and never
   commit it. It names, but never holds, the environment variable of a key (`key_env`). Pass it with
   `--site_config`. See [docs/usage.md](docs/usage.md#the-site-config-and-its-backends).

3. **Store the one secret the site's `key_env` names**, as a Nextflow secret, never in a file or a parameter. The
   pipeline accepts two names, `ANTHROPIC_API_KEY` and `LLM_KEY`:

   ```bash
   nextflow secrets set LLM_KEY <value>
   ```

   A site whose roles all run on `claude_code` names no key and needs no secret.

4. **Run the pipeline** against an atlas checkout, which it only reads:

   ```bash
   nextflow run chd-atlas/literature-pipeline -r <release> \
      -profile <singularity|apptainer|your institution's profile> \
      --input samplesheet.csv \
      --atlas <atlas checkout> \
      --site_config <site.yaml> \
      --reviewer "<the name the review page shows>" \
      --outdir <OUTDIR>
   ```

   `-r <release>` pins the pipeline version. `--reviewer` has no default: the review page names who reviews it, never a
   guess. Give parameters on the command line or in a `-params-file`, not in a `-c` config file. A container run has
   not been measured, and it needs the two images to be pullable; see
   [Container profiles](docs/usage.md#container-profiles).

5. **Try it first with `-profile test`.** It runs one gene (GATA4) from search to a package, offline and natively, on
   synthetic data: HTTP is answered from a recorded cassette, and every model role runs on the scripted fake backend of
   `tests/data/e2e/site/shadow.GATA4.yaml`. It needs `chd-curator` on the `PATH` and `CHD_ATLAS_ROOT` naming an atlas
   checkout at the commit `tests/data/e2e/atlas-commit` pins. The site names no key, and a run with no Nextflow secret defined completed normally, so it needs no secret.

   ```bash
   CHD_ATLAS_ROOT=<atlas checkout> nextflow run chd-atlas/literature-pipeline -profile test \
      --reviewer "<name>" --outdir <OUTDIR>
   ```

   Without `CHD_ATLAS_ROOT` the run stops at start with `Missing required parameter(s): atlas`.

What a run leaves for each gene is a proposal package under `<OUTDIR>/<GENE>/`. A gene whose every triaged hit is
excluded finishes as `nothing to read` instead: its triage decisions are published under `<OUTDIR>/<GENE>/`, and it
gets no package and no review page. Its row in `<OUTDIR>/pipeline_info/genes.tsv` says so.

## Running at EBI

The EBI partner's answers (2026-11-28) were: Slurm; Singularity, with Apptainer supported too; internet on the compute
nodes; and a gateway serving Gemini and DeepSeek behind one endpoint and one token. This is how each maps onto the
pipeline.

- **Scheduler.** The pipeline commits no scheduler profile. Use your institution's nf-core profile, which Nextflow
  loads from [nf-core/configs](https://github.com/nf-core/configs) at run time (`params.custom_config_base`), so the
  executor and queue settings come from there and not from this repository.
- **Containers.** `-profile singularity` or `-profile apptainer`. Both bind the atlas read-only and the answer cache
  read-write. The images are pinned by digest and pulled from GHCR. The packages are public (measured 2026-11-28T15:16:52Z,
  with no credentials: an anonymous token was granted and the v0.1.1 manifests answered HTTP 200 at the pinned digests), but
  no pull and no container run of this pipeline has been measured. See
  [Container profiles](docs/usage.md#container-profiles).
- **Internet.** The processes labelled `network` (`SEARCH`, `TRIAGE_REQUESTS`, `TEXTS`, `MERGE`, `PLACE`) reach
  PubMed, Europe PMC, OpenAlex and VariantValidator, so the node they run on needs outbound access.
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

chd-atlas/literature-pipeline was originally written by chd-atlas, the project's maintainers (the `manifest` of
`nextflow.config` records no individual contributors), and is licensed under Apache-2.0 (see `LICENSE`).

The layout of this documentation (README, `docs/usage.md`, `docs/output.md`) follows
[bigbio/sdrf-agentic-annotator](https://github.com/bigbio/sdrf-agentic-annotator) (MIT, Copyright Jonas Scheid), whose
structure an EBI reader will know. The text is this pipeline's own.

The pipeline follows nf-core guidelines and is built on the nf-core pipeline template (4.2.2); it is not an nf-core
pipeline.

## Contributions and support

If you would like to contribute to this pipeline, please see the [contributing guidelines](docs/CONTRIBUTING.md). For a
problem or a question, open an issue at <https://github.com/chd-atlas/literature-pipeline/issues>.

## Citations

The tools and services the pipeline uses are listed in [CITATIONS.md](CITATIONS.md): Nextflow, nf-core, nf-schema,
nf-test, and the services its processes call (PubMed E-utilities, Europe PMC, OpenAlex, VariantValidator).

This pipeline uses code and infrastructure developed and maintained by the [nf-core](https://nf-co.re) community, reused here under the [MIT license](https://github.com/nf-core/tools/blob/main/LICENSE); this pipeline is licensed under Apache-2.0.

> **The nf-core framework for community-curated bioinformatics pipelines.**
>
> Philip Ewels, Alexander Peltzer, Sven Fillinger, Harshil Patel, Johannes Alneberg, Andreas Wilm, Maxime Ulysse Garcia, Paolo Di Tommaso & Sven Nahnsen.
>
> _Nat Biotechnol._ 2020 Feb 13. doi: [10.1038/s41587-020-0439-x](https://dx.doi.org/10.1038/s41587-020-0439-x).
