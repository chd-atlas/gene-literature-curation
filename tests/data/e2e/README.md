# Synthetic end-to-end data

Everything here is synthetic. The PMIDs (`92000001`... for GATA4, `93000001`... for NKX2-5) are from a range far above
any PMID assigned when this was written (not checked against PubMed); every title, abstract, quote, finding and model
answer is made up and says so. Nothing is a real paper, title or model wording. The two genes are real (GATA4,
HGNC:4173; NKX2-5, HGNC:2488) because the atlas needs a published gene with no literature file; no variant is named.

The files take two genes from `search` to an integrated package, offline, with curator's own commands and no Nextflow
(`run-chain.sh`). The pipeline's whole-run, resume and module tests use these files.

| file | what it is |
|---|---|
| `spec.yaml` | the one hand-written source: papers, abstracts, triage answers, findings, which reader reports what |
| `generate.py` | turns the spec into `cassette/` and `site/` (run with the interpreter chd-curator lives in) |
| `cassette/` | generated, committed: curator's HTTP cassette (`<sha256>.json` + `.bin` per request) |
| `site/<scenario>.<GENE>.yaml` | generated, committed: curator site configs on the `fake` backend, answers inline, no path and no key |
| `site/mixed.yaml`, `site/nothing.yaml`, `site/both.yaml` | generated, committed: the three sites that serve both genes in one run (the `mixed`, `nothing` and `both` scenarios) |
| `check-drift.sh` | regenerates into a temporary folder and requires `cassette/` and `site/` byte-identical |
| `run-chain.sh <atlas> <work> <gene> [scenario]` | the chain, one gene |
| `test-chain.sh <atlas> [work parent]` | the drift check, then the chain for both genes and the variants (`shadow`, the non-shadow `hybrid`, `escalation`, `broken`, `nothing`, `mixed`), with assertions |
| `spec_tool.py` | small readers and checks over the spec for the shell scripts |
| `make-state.sh <atlas> <work> <GENE> <stage> [scenario]` | the pipeline's tests: `run-chain.sh` stopped after a stage (`RUN_CHAIN_STOP_AFTER`: search, decisions, triage, texts, batch, read, merge, compare), then `export-state`; `<work>/state` is what the next step starts from, `<work>/answers/` the requests, answers and decisions |
| `make-void-state.sh <atlas> <work> <GENE> [extra]` | the pipeline's tests: `run-chain.sh` to the end, then one verified finding approved with the atlas's own `literature review --approve` and its summary edited, so its approval is void (LIT015); `<work>/state` is the state CHECKS starts from; with `extra` a second, unrelated error is added |
| `samplesheet.csv` | the one-gene (GATA4) samplesheet `-profile test` reads (`conf/test.config`) |
| `spec-json.sh <GENE>` | one JSON line from the spec (run, run date, every PMID, the included ones, the batches, the batches with a judge manifest): the pipeline's tests read their lists from it, never copy them |

Regenerate after any edit of `spec.yaml` or `generate.py`:

```bash
<chd-curator's python> generate.py spec.yaml .
```

## One site per scenario and gene

The readers' and the judge's request keys are bare batch ids (`01`, `02`), which both genes share, and
the `fake` backend answers by key. So a site holds the answers of one gene's readers and judge, and a run of two genes in
one pipeline run needs the site chosen per gene. The exceptions are `mixed.yaml`, `nothing.yaml` and `both.yaml`, one site for both
genes: `mixed.yaml` holds both genes' triage answers (they are keyed by PMID and do not collide) and only GATA4's readers'
and judge's answers, `nothing.yaml` does the same with NKX2-5's triage answers replaced, and `both.yaml` holds both genes' readers' and judge's answers too.

## Scenarios

| scenario | sites | what it shows |
|---|---|---|
| `shadow` | `shadow.GATA4`, `shadow.NKX2-5` | `run-chain.sh` runs the screen with `--shadow` (the check answers every hit), then the whole chain. **The pipeline does not shadow here**: its tests and `-profile test` use these sites, the fake backend holds a synthetic `reference` entry in curator's register, so `--triage_shadow auto` leaves the screen unshadowed and the check answers only the hits the combine owes it (9 of GATA4's 18, measured). No real site runs that today |
| `hybrid` | the `shadow` sites | the same answers read as a non-shadow hybrid (no `--shadow` on `triage-combine`): `run-chain.sh`'s explicit scenario, run by `test-chain.sh` for GATA4, and what the pipeline's tests run on the `shadow` sites (see above) |
| `escalation` | `escalation.GATA4` | GATA4's check includes one audited `not_human_genetics` exclusion (PMID:92000010), so that class escalates, follow-up requests are written and a second check round runs; triage only, no reading is scripted (the included set differs from `shadow`'s) |
| `mixed` | `mixed.yaml` (one site for both genes) | both genes' triage answers plus GATA4's readers and judge, each repeated three times. GATA4 runs the whole chain; NKX2-5's readers get GATA4's batch `01` answer and `check-batch` refuses it on all three attempts ("cites PMID:92000001, which is not in batch 01"), so one gene of two fails on content |
| `nothing` | `nothing.NKX2-5`, `nothing.yaml` (both genes) | NKX2-5's five hits are all excluded (the spec's `nothing_triage` replaces the two included papers' answers), so `texts` reads nothing (exit 0) and `batch` refuses with exit 2 and the stdout line `error: NKX2-5: no paper to read`; no page, no package. `nothing.yaml` is the one site of a run of both genes (GATA4 runs the whole chain); `run-chain.sh` stops at the refusal |
| `both` | `both.yaml` (one site for both genes) | both genes' triage answers; a reader's or the judge's key shared by both genes lists GATA4's answer and then NKX2-5's, so a gene's request takes the first and, when `check-batch` refuses it (it cites the other gene's PMIDs), its retry takes the second. Both genes run the whole chain to a package (the pipeline's shared-base test) |
| `broken` | `broken.GATA4`, `broken.NKX2-5` | NKX2-5's extract answer for batch `01` is one `check-batch` refuses (`count_unit: not_a_unit`), three times (the attempt and its two retries), so `ask --role extract` exits 1 (`run-chain.sh` pins the refusal: summary line `failed 1 (01)`, three attempts, and the text `count_unit: 'not_a_unit' is not valid`; any other cause of exit 1 fails the run); GATA4's site is the `shadow` one |

### GATA4 (18 hits)

| PMIDs | triage (screen and check agree) | reading |
|---|---|---|
| 92000001 | included | batch `01`; both readers agree (family, segregation) |
| 92000002 | included | batch `01`; the readers differ in `screened` (80 and 82): the judge settles it (82) |
| 92000003 | included | batch `02`; both agree (case report) |
| 92000004 | included | batch `02`; both report the exome cohort; only the blind reader reports the replication cohort: the judge adopts it |
| 92000005 | included | batch `03`; both readers exclude the paper (`no_finding_in_gene`) |
| 92000006 | included | batch `03`; both agree |
| 92000007 to 92000014 | excluded, `not_human_genetics` (8 hits, one trusted class, so the audit samples 5 of them) | none |
| 92000015, 92000016 | excluded, `not_chd` (risky: always sent to the check) | none |
| 92000017 | excluded, `no_finding_in_gene` (risky) | none |
| 92000018 | excluded, `other`; PubMed has no abstract (a thin hit: always sent to the check) | none |

With run id `r1` the audit samples 92000007, 92000010, 92000012, 92000013, 92000014 of the eight
(curator's `audit_sample`), so `escalation` makes the check include 92000010. That sample was measured once (curator 3e9c7b9); `test-chain.sh` asserts it as round 1's check requests.

### NKX2-5 (5 hits)

| PMIDs | triage | reading |
|---|---|---|
| 93000001, 93000002 | included | one batch (`01`); the readers agree on both findings, so `compare` writes no judge manifest and the judge is skipped |
| 93000003 | excluded, `not_human_genetics` | none |
| 93000004 | excluded, `not_chd` | none |
| 93000005 | excluded, `review_article` | none |

## What the data is bound to

* **The atlas pin.** The judge's answers name final finding ids, which are the atlas's `LIT` counter
  plus a rank, so `run-chain.sh` refuses an atlas whose counter is not `lit_counter` in the spec
  (116 at the commit named in `atlas-commit`, the file CI reads the pin from). It also refuses an atlas that builds another PubMed query for a gene than the
  spec's `query`, because the cassette is keyed by that URL.
* **The batch plan.** `batch --budget-kb 1` must plan the spec's `expected_batches`, else the run stops.
* **No key, no network.** The script unsets `NCBI_API_KEY` and `CHD_CURATOR_HTTP_RECORD`; a request the
  cassette lacks is a `CassetteMiss`, never a live call.

## What the cassette answers

Hosts are only the ones below. Each paper's text is its abstract only: Europe PMC finds no record
(`hitCount: 0`), OpenAlex answers 404, and the PubMed record carries no PMC id and no DOI, so no PMC or
publisher request follows. No VariantValidator request exists: no finding names a variant, so `normalise` has none to place.

| request | answered for |
|---|---|
| `GET eutils.ncbi.nlm.nih.gov/entrez/eutils/esearch.fcgi?db=pubmed&term=<query>&retmode=json&retmax=500&retstart=0&tool=chd-curator` | `search`, once per gene |
| `.../efetch.fcgi?db=pubmed&id=<ids>&rettype=abstract&retmode=xml&tool=chd-curator` | `triage-requests` (every hit) and `texts` (the included ones) |
| `.../esummary.fcgi?db=pubmed&id=<ids>&retmode=json&tool=chd-curator` | `triage-requests` (every hit), `texts` (the included ones) and `merge` (the papers the first reader cites) |
| `GET www.ebi.ac.uk/europepmc/webservices/rest/search?query=EXT_ID:<pmid>%20AND%20SRC:MED&resultType=core&format=json` | `texts`, per included paper: no hit |
| `GET api.openalex.org/works/pmid:<pmid>` | `texts`, per included paper: 404 |

An included set that differs from the spec's (a check that includes another hit) asks PubMed for
another id list, which the cassette lacks: that is why `escalation` stops after `triage-apply`.

## Rules the data follows

* A finding with no variant needs `variant_classes` and `carriers` (the atlas's `design_rules`), and a
  `case_report` screens exactly one; the data satisfies both without naming a variant.
* A reader's `extracted_by` is set by `ask` from the role and the model name, never taken from the
  answer; the data writes the same value so no answer is marked "set by ask".
* The answers are fixed text keyed by request key; the fake backend does not read the request, so a
  changed prompt changes nothing here. What the data proves is curator's code path, not a model.
