# chd-atlas/literature-pipeline: Changelog

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/)
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## v0.1.0dev - [unreleased<!-- TODO nf-core: replace with date on release -->]

Initial release of chd-atlas/literature-pipeline, created with the [nf-core](https://nf-co.re/) template.

### `Added`

- The whole pipeline: each gene goes from a PubMed search to a proposal package (triage, reading, judging, assembling, a review page, a report). A gene that fails on content (curator exit 1) is dropped and the run goes on; `pipeline_info/genes.tsv` lists every gene as packaged, nothing to read or failed. A gene whose triage leaves no paper to read finishes as `nothing to read` (its triage decisions are published, no package) instead of stopping the run.
- `--reviewer`, required: the name the review page shows.
- `-profile test` runs GATA4 end to end offline on synthetic data.

### `Fixed`

### `Dependencies`

### `Deprecated`
