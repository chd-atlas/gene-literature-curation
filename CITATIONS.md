# chd-atlas/gene-literature-curation: Citations

## Pipeline

- [Nextflow](https://pubmed.ncbi.nlm.nih.gov/28398311/)

  > Di Tommaso P, Chatzou M, Floden EW, Barja PP, Palumbo E, Notredame C. Nextflow enables reproducible computational workflows. Nat Biotechnol. 2017 Apr 11;35(4):316-319. doi: 10.1038/nbt.3820. PubMed PMID: 28398311.

- [nf-core](https://pubmed.ncbi.nlm.nih.gov/32055031/)

  > Ewels PA, Peltzer A, Fillinger S, Patel H, Alneberg J, Wilm A, Garcia MU, Di Tommaso P, Nahnsen S. The nf-core framework for community-curated bioinformatics pipelines. Nat Biotechnol. 2020 Mar;38(3):276-278. doi: 10.1038/s41587-020-0439-x. PubMed PMID: 32055031.

- [nf-schema](https://github.com/nextflow-io/nf-schema), the plugin that validates the parameters and the samplesheet (pinned in `nextflow.config`).

- [nf-test](https://www.nf-test.com), the test framework (`tests/`).

## Services the pipeline calls

A service is listed only if a process of this pipeline runs a `chd-curator` command that calls it. All four are reached
by processes labelled `network`.

- [PubMed E-utilities](https://www.ncbi.nlm.nih.gov/books/NBK25497/) (NCBI): the search, the records of the hits, and the
  titles and identifiers of cited papers. Called by `SEARCH`, `TRIAGE_REQUESTS`, `TEXTS` and `MERGE`.
  NCBI's policies page requests that any subsequent use of NLM's public-domain information give NLM appropriate
  acknowledgment (<https://www.ncbi.nlm.nih.gov/home/about/policies/>); it names no citation for the E-utilities.

- [Europe PMC REST API](https://europepmc.org/RestfulWebService): full texts and supplements of open-access papers.
  Called by `TEXTS`. Europe PMC's documentation pages answered 403 behind a challenge when read, so no citation request
  is reproduced here; check its site for one.

- [OpenAlex](https://docs.openalex.org): the open-access locations of a paper. Called by `TEXTS`.
  Its documentation page (<https://docs.openalex.org>) loads its text with scripts, so no citation request could be read
  from it. None is reproduced here; check its site for one.

- [VariantValidator](https://variantvalidator.org): the normalisation of the variants a paper reports. Called by `PLACE`.

  Its documentation (the README of <https://github.com/openvar/variantValidator>, reached from the service's "Cite us" link) asks that work it contributes to cite both of:

  > Freeman PJ, Hart RK, Gretton LJ, Brookes AJ, Dalgleish R. VariantValidator: Accurate validation, mapping, and formatting of sequence variation descriptions. Hum Mutat. 2018 Jan;39(1):61-68. doi: 10.1002/humu.23348. PubMed PMID: 28967166.

  > Freeman PJ, Wagstaff JF, Fokkema IFAC, Cutting GR, Rehm HL, Davies AC, den Dunnen JT, Gretton LJ, Dalgleish R. Standardizing variant naming in literature with VariantValidator to increase diagnostic rates. Nat Genet. 2024 Nov;56(11):2284-2286. doi: 10.1038/s41588-024-01938-w. PubMed PMID: 39358598.

The model backends a site config names (`claude_code`, `anthropic`, `openai_compat`, a local server) are chosen by the
site, not by this pipeline; cite the model you used.

## Software

- [chd-curator](https://github.com/chd-atlas/curator), the command line every process runs (v0.1.6.10).

- [Docker](https://www.docker.com/), [Singularity](https://sylabs.io/docs/) and [Apptainer](https://apptainer.org/), the container engines the profiles can use.

> You can read more about reproducibility of pipelines with containers in [the nf-core documentation](https://nf-co.re/docs/usage/getting_started/introduction).
