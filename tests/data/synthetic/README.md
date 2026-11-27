# Synthetic test data for the model modules

Everything here is synthetic. The PMIDs (`9100000n`), the papers, the findings, the quotes and every
sentence are made up: no paper text, abstract, title or model wording is real.

Copied from the curator repository, commit `3e9c7b9` (Apache-2.0, the same licence as this
repository), `tests/fixtures/`:

| here | there |
|---|---|
| `curation/literature/TBX5.yaml` | `run/curation/literature/TBX5.yaml` |
| `local/literature/texts/` | `run/local/literature/texts/` |
| `local/literature/runs/TBX5/r1/` | `run/local/literature/runs/TBX5/r1/` |
| `run-judge/` | `run-judge/` |

Two changes were made to the copies. Each `placement: unplaced` variant carries
`review_status: not_accessible` and a `review_note`, because the atlas's current validator
refuses an unplaced variant without a review mark (LIT022, "a unplaced variant needs
review_status"; measured on atlas `eb364c9`), and the fixture predates that rule. A review mark is
outside the approval digest, so the approved finding in `TBX5.yaml` keeps its digest.
`publications.yaml` is new: synthetic records for the four PMIDs, so that `merge` fetches nothing.

Nothing here is a state to read from. The tests build one at test time, against the atlas named by
`CHD_ATLAS_ROOT`, with `prepare.sh`:

- `build_state.sh` makes the state before any reader: the atlas's own curation, TBX5's literature
  file replaced by the synthetic one, the synthetic Publications added, the LIT counter raised to
  9001 and the run `r1` without `extract/` and `verify/`.
- `build_judge_state.sh` lays both readers' passes into that state and runs curator's own `merge`
  and `compare` over it, which gives the judge its state.
- `make_replay.py` writes a site config that puts every role on a replay backend, the recorded
  answers (in the shape of curator's `reader.answer.json`, `judge.answer.json` and
  `triage.answer.json`, made from the files above) and the request rows.

Never commit the output of these scripts: it holds the atlas's curation.
