#!/usr/bin/env python3
"""Small readers and checks over spec.yaml for run-chain.sh (run with chd-curator's interpreter).

    spec_tool.py get <spec> <key>                     a top-level scalar (run, run_on, budget_kb, lit_counter)
    spec_tool.py query <spec> <GENE>                  the PubMed query the spec holds for the gene
    spec_tool.py batches <spec> <GENE> <batches.json> exit 1 unless curator's batches are the spec's
    spec_tool.py judges <spec> <GENE>                 the batch ids the spec expects a judge manifest for
    spec_tool.py summary <spec> <GENE>                one JSON object: run, run_on, pmids (every hit), included (the check's
                                                      included hits), batches (the spec's expected batches) and judges
                                                      (the batch ids that get a judge manifest); the pipeline's
                                                      tests read their PMID lists from here
    spec_tool.py package <spec> <GENE> <package.json> <atlas commit> <roles> <base.json>
                                                      exit 1 unless package.json is the synthetic run's: symbol, run id,
                                                      the atlas commit, the base's three files with the digests
                                                      <base.json> (the run's own `chd-curator base` output) holds, and
                                                      exactly these roles (comma separated), every one `test-backend`
"""

from __future__ import annotations

import json
import sys
from pathlib import Path

from ruamel.yaml import YAML


def _spec(path: str) -> dict:
    return YAML(typ="safe").load(Path(path).read_text(encoding="utf-8"))


def main(argv: list[str]) -> int:
    command, spec = argv[0], _spec(argv[1])
    if command == "get":
        print(spec[argv[2]])
        return 0
    gene = spec["genes"][argv[2]]  # every command below names a gene
    if command == "query":
        print(gene["query"])
        return 0
    if command == "batches":
        planned = json.loads(Path(argv[3]).read_text(encoding="utf-8"))["batches"]
        got = {b["id"]: [int(p.removeprefix("PMID:")) for p in b["papers"]] for b in planned}
        want = {k: list(v) for k, v in gene["expected_batches"].items()}
        if got != want:
            print(f"batches differ: curator planned {got}, the spec expects {want}", file=sys.stderr)
            return 1
        return 0
    if command == "summary":
        papers = gene["papers"]
        judged = sorted(
            batch
            for batch, pmids in gene["expected_batches"].items()
            if any(f["paper"] in pmids for f in gene["findings"] if "judge" in f)
        )
        out = {
            "run": spec["run"],
            "run_on": spec["run_on"],
            "pmids": sorted(p["pmid"] for p in papers),
            "included": sorted(p["pmid"] for p in papers if p["triage"]["check"][0] == "included"),
            "batches": {k: list(v) for k, v in gene["expected_batches"].items()},
            "judges": judged,
        }
        print(json.dumps(out, sort_keys=True))
        return 0
    if command == "judges":
        names = {f["name"]: f for f in gene["findings"]}
        batches = set()
        for f in names.values():
            if "judge" in f:
                for batch, pmids in gene["expected_batches"].items():
                    if f["paper"] in pmids:
                        batches.add(batch)
        print(" ".join(sorted(batches)))
        return 0
    if command == "package":
        package = json.loads(Path(argv[3]).read_text(encoding="utf-8"))
        roles = sorted(argv[5].split(","))
        got = sorted(m["role"] for m in package["models"])
        problems = []
        if package.get("symbol") != argv[2]:
            problems.append(f"symbol {package.get('symbol')}")
        if package.get("run_id") != spec["run"]:
            problems.append(f"run_id {package.get('run_id')}")
        if package.get("atlas_commit") != argv[4]:
            problems.append(f"atlas_commit {package.get('atlas_commit')}")
        base = package.get("base") or {}
        if sorted(base) != [
            "curation/.id_registry.yaml",
            f"curation/literature/{argv[2]}.yaml",
            "curation/publications.yaml",
        ]:
            problems.append(f"base files {sorted(base)}")
        want_base = json.loads(Path(argv[6]).read_text(encoding="utf-8")).get("digests")
        if base != want_base:
            problems.append(f"base digests {base}, base.json holds {want_base}")
        if got != roles:
            problems.append(f"model roles {got}, wanted {roles}")
        if any(m["verdict"] != "test-backend" for m in package["models"]):
            problems.append("a model verdict is not test-backend")
        if problems:
            print("package.json: " + "; ".join(problems), file=sys.stderr)
            return 1
        return 0
    print(__doc__, file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
