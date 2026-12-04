"""Builds, at test time, what the model modules are asked and what the replay backend answers.

Usage: make_replay.py <dest>   (run with the interpreter chd-curator lives in)

Writes under <dest>:
  site.yaml                  every role on a replay backend, one directory of recorded answers per role
  replay/<role>/<key>.json   the recorded answers: the reader and judge answers in the shape of
                             curator's reader.answer.json and judge.answer.json, made from the
                             synthetic extract/, verify/ and run-judge/ files beside this script;
                             the triage answers in the shape of triage.answer.json
  requests/<name>.jsonl      the request rows: synthetic (a key, the gene, the batch, the mode and a
                             stub input), since a replay backend answers by key alone

Every paper, finding and sentence is synthetic (see README.md).
"""

from __future__ import annotations

import json
import sys
from pathlib import Path

from ruamel.yaml import YAML

HERE = Path(__file__).resolve().parent
RUN = HERE / "local" / "literature" / "runs" / "TBX5" / "r1"
YAML_SAFE = YAML(typ="safe")


def _load(path: Path):
    return YAML_SAFE.load(path.read_text(encoding="utf-8"))


def reader_answer(directory: str, batch: str) -> dict:
    stem = RUN / directory / f"batch-{batch}"
    return {
        "findings": _load(stem.with_suffix(".findings.yaml"))["findings"],
        "evidence": _load(stem.with_suffix(".evidence.yaml")),
        "papers": json.loads(stem.with_suffix(".papers.json").read_text(encoding="utf-8")),
        "report": stem.with_suffix(".report.md").read_text(encoding="utf-8"),
    }


def judge_answer(batch: str) -> dict:
    return {
        "findings": _load(HERE / "run-judge" / "judging" / f"judge-{batch}.findings.yaml")[
            "findings"
        ],
        "decisions": _load(HERE / "run-judge" / "judge" / f"judge-{batch}.decisions.yaml"),
    }


def _record(directory: Path, key: str, answer: dict) -> None:
    directory.mkdir(parents=True, exist_ok=True)
    name = "".join(c if c.isalnum() or c in "._-" else "_" for c in key) + ".json"
    (directory / name).write_text(json.dumps({"text": json.dumps(answer)}) + "\n", encoding="utf-8")


def _requests(path: Path, rows: list[dict]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text("".join(json.dumps(r) + "\n" for r in rows), encoding="utf-8")


def _batch_row(batch: str, key: str | None = None, judge: bool = False) -> dict:
    # The manifest names the key: the answer cache is keyed by the input, not by the key.
    row = {
        "key": key or batch,
        "gene": "TBX5",
        "batch": batch,
        "mode": "new",
        "inputs": {
            "manifest": f"synthetic batch {batch} for {key or batch}",
            "texts": "synthetic texts",
            "registries": "synthetic registries",
        },
    }
    if judge:
        row["inputs"]["owner_notes"] = "none"
    return row


def main(dest: Path) -> None:
    dest.mkdir(parents=True, exist_ok=True)
    replay = dest / "replay"
    for batch in ("01", "02"):
        _record(replay / "extract", batch, reader_answer("extract", batch))
        _record(replay / "blind-read", batch, reader_answer("verify", batch))
    _record(replay / "judge", "01", judge_answer("01"))
    _requests(dest / "requests" / "extract-01.jsonl", [_batch_row("01")])
    _requests(dest / "requests" / "extract-02.jsonl", [_batch_row("02")])
    _requests(dest / "requests" / "judge-01.jsonl", [_batch_row("01", judge=True)])
    # An answer the atlas refuses: a count_unit no finding may carry, so check-batch exits 1.
    refused = reader_answer("extract", "01")
    refused["findings"][0]["count_unit"] = "not_a_unit"
    _record(replay / "extract", "refused", refused)
    _requests(dest / "requests" / "extract-refused.jsonl", [_batch_row("01", "refused")])
    # A request of a real batch whose key has no recorded answer: ask exits 1 for it.
    _requests(dest / "requests" / "extract-unanswered.jsonl", [_batch_row("01", "unrecorded")])
    # The same two failures for the blind reader and the judge (each in its own replay folder: the replay backend looks a
    # key up under the role's own folder).
    refused = reader_answer("verify", "01")
    refused["findings"][0]["count_unit"] = "not_a_unit"
    _record(replay / "blind-read", "refused", refused)
    _requests(dest / "requests" / "blind-read-refused.jsonl", [_batch_row("01", "refused")])
    _requests(dest / "requests" / "blind-read-unanswered.jsonl", [_batch_row("01", "unrecorded")])
    refused = judge_answer("01")
    refused["findings"][0]["count_unit"] = "not_a_unit"
    _record(replay / "judge", "refused", refused)
    _requests(dest / "requests" / "judge-refused.jsonl", [_batch_row("01", "refused", judge=True)])
    _requests(dest / "requests" / "judge-unanswered.jsonl", [_batch_row("01", "unrecorded", judge=True)])

    hits = [
        ("PMID:91000002", "included", "none", "A synthetic proband with a TBX5 variant."),
        (
            "PMID:91000004",
            "excluded",
            "not_human_genetics",
            "A synthetic mouse model, not a human report.",
        ),
    ]
    for role in ("triage-screen", "triage-check"):
        for pmid, decision, reason, why in hits:
            answer = {"pmid": pmid, "decision": decision, "reason": reason, "why": why}
            _record(replay / role, pmid, answer)
        rows = [
            {"key": pmid, "gene": "TBX5", "inputs": {"gene": "TBX5", "hit": f"synthetic hit {pmid}"}}
            for pmid, *_ in hits
        ]
        # A third hit nobody recorded an answer for: the row comes back as an error row.
        rows.append(
            {
                "key": "PMID:91000003",
                "gene": "TBX5",
                "inputs": {"gene": "TBX5", "hit": "synthetic hit PMID:91000003"},
            }
        )
        _requests(dest / "requests" / f"{role}.jsonl", rows)

    models = {
        "triage-screen": "replay-screen",
        "triage-check": "replay-check",
        "extract": "replay-reader-a",
        "blind-read": "replay-reader-b",
        "judge": "replay-judge",
    }
    lines = ["roles:"]
    for role, model in models.items():
        lines += [
            f"  {role}:",
            f"    id: {role}-replay",
            "    kind: replay",
            f"    model: {model}",
            f"    settings: {{dir: {json.dumps(str(replay / role))}}}",
            "    context_tokens: 200000",
            "    concurrency: 1",
        ]
    (dest / "site.yaml").write_text("\n".join(lines) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main(Path(sys.argv[1]))
