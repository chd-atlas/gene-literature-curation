#!/usr/bin/env python3
"""Turns spec.yaml into the committed offline test data: an HTTP cassette and fake-backend sites.

Usage (run with the interpreter chd-curator is installed in, which holds curator and ruamel):

    generate.py <spec.yaml> <out dir>

Writes under <out dir>:

  cassette/        the recorded HTTP of every request the chain makes, one `<h>.json` + `<h>.bin`
                   pair each, in curator's `CHD_CURATOR_HTTP_CASSETTE` format. The file name and
                   the `.json` are written by curator's own `chd_curator.http._key` and `_record`,
                   never re-implemented here. `<h>` hashes the URL, so a URL this file builds
                   differently from curator's builds a file curator never reads: run-chain.sh
                   ends in a `CassetteMiss` then, which is the check on the URLs below.
  site/<scenario>.<GENE>.yaml
                   a curator site config on the `fake` backend with the answers inline
                   (`settings.answers`), no path and no key. One file per scenario and gene
                   because the readers' and the judge's request keys are bare batch ids ("01"),
                   which two genes share.

Everything written is a function of the spec alone: no clock, no random number, no environment, and
every collection is written in a fixed order, so two runs give byte-identical output.

Scenarios: `shadow` (also what a hybrid, non-shadow run reads), `broken` (NKX2-5's first extract
batch answer is one `check-batch` refuses, three times: the attempt and its two retries),
`escalation` (GATA4 only; the check includes one audited trusted-class exclusion; triage only),
`mixed` (one site for both genes: GATA4's readers answer NKX2-5's batch too, which check-batch refuses),
`nothing` (NKX2-5's five hits all excluded; `nothing.NKX2-5.yaml`, and `nothing.yaml` for a run of both genes),
`both` (`both.yaml`: one site on which both genes are packaged: a shared key holds GATA4's answer, then NKX2-5's, for the retry).
"""

from __future__ import annotations

import copy
import json
import sys
import urllib.request
from email.message import Message
from pathlib import Path
from urllib.parse import urlencode

from chd_curator import http as curator_http
from ruamel.yaml import YAML

EUTILS = "https://eutils.ncbi.nlm.nih.gov/entrez/eutils/"
TOOL = "chd-curator"
EPMC_BASE = "https://www.ebi.ac.uk/europepmc/webservices/rest/"
OPENALEX_BASE = "https://api.openalex.org/works/"
WHERE = "Abstract"
ATOMIC_ANSWERS = ("triage-screen", "triage-check", "extract", "blind-read", "judge")
BROKEN_COUNT_UNIT = "not_a_unit"  # a count_unit no finding may carry, so check-batch refuses it
FINDING_KEYS = (
    "name",
    "paper",
    "by",
    "design",
    "count_unit",
    "screened",
    "carriers",
    "extract_screened",
    "methods",
    "phenotypes",
    "lesion_groups",
    "summary",
    "evidence",
    "judge",
)


class SpecError(Exception):
    pass


# --------------------------------------------------------------------------- the spec


def load_spec(path: Path) -> dict:
    spec = YAML(typ="safe").load(path.read_text(encoding="utf-8"))
    if spec.get("format") != 1:
        raise SpecError("spec.yaml: format must be 1")
    for gene, g in spec["genes"].items():
        pmids = [p["pmid"] for p in g["papers"]]
        if len(set(pmids)) != len(pmids):
            raise SpecError(f"{gene}: a PMID is repeated")
        for f in g["findings"]:
            unknown = set(f) - set(FINDING_KEYS)
            if unknown:
                raise SpecError(f"{gene} {f.get('name')}: unknown keys {sorted(unknown)}")
        for p in g["papers"]:
            for tier in ("screen", "check"):
                if len(p["triage"][tier]) != 3:
                    raise SpecError(f"{gene} {p['pmid']}: {tier} needs [decision, reason, why]")
    return spec


def _paper(g: dict, pmid: int) -> dict:
    return next(p for p in g["papers"] if p["pmid"] == pmid)


def _batch_of(g: dict, pmid: int) -> str:
    for batch, pmids in g["expected_batches"].items():
        if pmid in pmids:
            return batch
    raise SpecError(f"{pmid} is in no expected batch")


# --------------------------------------------------------------------------- the cassette


def _record(
    directory: Path,
    url: str,
    body: bytes,
    content_type: str,
    status: int = 200,
    reason: str = "OK",
) -> None:
    headers = Message()
    headers["Content-Type"] = content_type
    request = urllib.request.Request(url)
    curator_http._record(directory, request, status, reason, url, headers, body)


def _eutils(endpoint: str, params: dict[str, str]) -> str:
    # The order of `params` is curator's: urlencode keeps it, and `tool` comes last.
    return f"{EUTILS}{endpoint}.fcgi?{urlencode({**params, 'tool': TOOL})}"


def _xml_escape(text: str) -> str:
    return text.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")


def _efetch_body(papers: list[dict]) -> bytes:
    articles = []
    for p in papers:
        abstract = (
            ""
            if p["abstract"] is None
            else f"<Abstract><AbstractText>{_xml_escape(p['abstract'])}</AbstractText></Abstract>"
        )
        articles.append(
            "<PubmedArticle><MedlineCitation>"
            f'<PMID Version="1">{p["pmid"]}</PMID>'
            f"<Article><ArticleTitle>{_xml_escape(p['title'])}</ArticleTitle>{abstract}"
            "<PublicationTypeList><PublicationType>Journal Article</PublicationType>"
            "</PublicationTypeList></Article></MedlineCitation></PubmedArticle>"
        )
    xml = '<?xml version="1.0" ?>\n<PubmedArticleSet>' + "".join(articles) + "</PubmedArticleSet>\n"
    return xml.encode("utf-8")


def _esummary_body(papers: list[dict], journal: str) -> bytes:
    result: dict = {"uids": [str(p["pmid"]) for p in papers]}
    for p in papers:
        result[str(p["pmid"])] = {
            "uid": str(p["pmid"]),
            "title": p["title"],
            "fulljournalname": journal,
            "pubdate": f"{p['year']} Jan",
            "authors": [{"name": "Synthetic A"}, {"name": "Synthetic B"}],
            "articleids": [{"idtype": "pubmed", "value": str(p["pmid"])}],
        }
    return (json.dumps({"header": {"type": "esummary"}, "result": result}, sort_keys=True) + "\n").encode()


def _search_body(papers: list[dict]) -> bytes:
    ids = [str(p["pmid"]) for p in papers]
    body = {"esearchresult": {"count": str(len(ids)), "idlist": ids}}
    return (json.dumps(body, sort_keys=True) + "\n").encode()


def write_cassette(spec: dict, out: Path) -> None:
    cassette = out / "cassette"
    journal = spec["journal"]
    for gene, g in spec["genes"].items():
        papers = sorted(g["papers"], key=lambda p: p["pmid"])  # esearch order = PMID order
        # search
        url = _eutils(
            "esearch",
            {
                "db": "pubmed",
                "term": g["query"],
                "retmode": "json",
                "retmax": "500",
                "retstart": "0",
            },
        )
        _record(cassette, url, _search_body(papers), "application/json")
        # triage-requests: every hit, in the order the literature file lists them
        _record_pubmed(cassette, papers, journal)
        # the papers a later step fetches again are the included ones
        included = [p for p in papers if p["triage"]["check"][0] == "included"]
        _record_pubmed(cassette, included, journal)
        for p in included:
            _record_nothing_found(cassette, p["pmid"])
        # merge asks PubMed for the papers the first reader cites, to write their Publications
        cited = sorted({f["paper"] for f in g["findings"] if f.get("by") != "blind"})
        by_pmid = {p["pmid"]: p for p in papers}
        ids = ",".join(str(n) for n in cited)
        url = _eutils("esummary", {"db": "pubmed", "id": ids, "retmode": "json"})
        _record(
            cassette,
            url,
            _esummary_body([by_pmid[n] for n in cited], journal),
            "application/json",
        )


def _record_nothing_found(cassette: Path, pmid: int) -> None:
    """Europe PMC and OpenAlex know nothing of the paper, so its text is its abstract only. The
    paper has no PMC id and no DOI in its esummary, so no PMC or publisher request follows."""
    url = f"{EPMC_BASE}search?query=EXT_ID:{pmid}%20AND%20SRC:MED&resultType=core&format=json"
    body = {
        "version": "synthetic",
        "hitCount": 0,
        "request": {"queryString": f"EXT_ID:{pmid} AND SRC:MED"},
        "resultList": {"result": []},
    }
    _record(cassette, url, (json.dumps(body, sort_keys=True) + "\n").encode(), "application/json")
    url = f"{OPENALEX_BASE}pmid:{pmid}"
    body = {"error": "Not Found", "message": "synthetic: OpenAlex has no such work"}
    _record(
        cassette,
        url,
        (json.dumps(body, sort_keys=True) + "\n").encode(),
        "application/json",
        404,
        "Not Found",
    )


def _record_pubmed(cassette: Path, papers: list[dict], journal: str) -> None:
    ids = ",".join(str(p["pmid"]) for p in papers)
    url = _eutils(
        "efetch", {"db": "pubmed", "id": ids, "rettype": "abstract", "retmode": "xml"}
    )
    _record(cassette, url, _efetch_body(papers), "text/xml")
    url = _eutils("esummary", {"db": "pubmed", "id": ids, "retmode": "json"})
    _record(cassette, url, _esummary_body(papers, journal), "application/json")


# --------------------------------------------------------------------------- the answers


def _json(answer: dict) -> str:
    return json.dumps(answer, sort_keys=True, ensure_ascii=False)


def triage_answer(pmid: int, tier: list) -> str:
    decision, reason, why = tier
    return _json({"pmid": f"PMID:{pmid}", "decision": decision, "reason": reason, "why": why})


def _finding(g: dict, f: dict, fid: str, extracted_by: str, screened: int) -> dict:
    return {
        "id": fid,
        "publication": f"PMID:{f['paper']}",
        "design": f["design"],
        "count_unit": f["count_unit"],
        "screened": screened,
        "carriers": dict(zip(("de_novo", "inherited", "origin_unknown"), f["carriers"], strict=True)),
        "variant_classes": ["snv_indel"],
        "methods": list(f["methods"]),
        "phenotypes": list(f["phenotypes"]),
        "lesion_groups": list(f["lesion_groups"]),
        "syndromic": "isolated",
        "shares_probands_with": "unknown",
        "locators": [{"kind": "in_text", "element": WHERE}],
        "summary": f["summary"],
        "extracted_by": extracted_by,
    }


def _local_ids(g: dict, findings: list[dict], prefix: str) -> dict[str, str]:
    """`CHDA:LIT:<prefix><batch><nnn>` per finding name: nnn counts from 001 within its batch."""
    seen: dict[str, int] = {}
    ids: dict[str, str] = {}
    for f in findings:
        batch = _batch_of(g, f["paper"])
        seen[batch] = seen.get(batch, 0) + 1
        ids[f["name"]] = f"CHDA:LIT:{prefix}{batch}{seen[batch]:03d}"
    return ids


def final_ids(spec: dict, g: dict) -> dict[str, str]:
    """The ids `merge` then `assemble` give: the counter plus the rank in (year, PMID, position).

    `merge` numbers what the first reader reported; `assemble` then numbers the findings a judge
    added, after those (README: numbered from the LIT counter, in the same order)."""
    reported = [f for f in g["findings"] if f.get("by") != "blind"]
    added = [f for f in g["findings"] if f.get("by") == "blind" and f.get("judge", {}).get("decision") == "second"]
    ids: dict[str, str] = {}
    n = spec["lit_counter"]
    for group in (reported, added):
        order = sorted(
            group, key=lambda f: (_paper(g, f["paper"])["year"], f["paper"], g["findings"].index(f))
        )
        for f in order:
            n += 1
            ids[f["name"]] = f"CHDA:LIT:{n:07d}"
    return ids


def reader_answers(spec: dict, g: dict, role: str) -> dict[str, str]:
    """Per batch key, the reader's answer text."""
    first = role == "extract"
    prefix = "09" if first else "08"
    skill = "literature-extract" if first else "literature-verify"
    by = f"agent:{skill}/{spec['models'][role]}"
    mine = [f for f in g["findings"] if f.get("by", "both") in ("both", "extract" if first else "blind")]
    ids = _local_ids(g, mine, prefix)
    answers: dict[str, str] = {}
    for batch, pmids in g["expected_batches"].items():
        findings, evidence, papers = [], {}, []
        for f in mine:
            if _batch_of(g, f["paper"]) != batch:
                continue
            screened = f["extract_screened"] if first and "extract_screened" in f else f["screened"]
            findings.append(_finding(g, f, ids[f["name"]], by, screened))
            evidence[ids[f["name"]]] = [{**e, "where": WHERE} for e in f["evidence"]]
        for pmid in pmids:
            p = _paper(g, pmid)
            if "reader_exclude" in p:
                papers.append({"pmid": f"PMID:{pmid}", "exclude": dict(p["reader_exclude"])})
            else:
                papers.append(
                    {"pmid": f"PMID:{pmid}", "study_type": p["study_type"], "reading": p["reading"]}
                )
        report = "Read the abstract of " + ", ".join(f"PMID:{n}" for n in pmids) + "; synthetic, no problems."
        answers[batch] = _json(
            {"findings": findings, "evidence": evidence, "papers": papers, "report": report}
        )
    return answers


def judge_answers(spec: dict, g: dict) -> dict[str, str]:
    """Per batch key with something to judge, the judge's answer text."""
    final = final_ids(spec, g)
    blind_ids = _local_ids(g, [f for f in g["findings"] if f.get("by", "both") in ("both", "blind")], "08")
    judge_by = f"agent:literature-extract/{spec['models']['extract']}"
    blind_by = f"agent:literature-verify/{spec['models']['blind-read']}"
    out: dict[str, dict] = {}
    adopted_seen: dict[str, int] = {}
    for f in g["findings"]:
        if "judge" not in f:
            continue
        batch = _batch_of(g, f["paper"])
        entry = out.setdefault(batch, {"findings": [], "decisions": {}})
        j = f["judge"]
        if f.get("by") == "blind":
            adopted_seen[batch] = adopted_seen.get(batch, 0) + 1
            local = f"CHDA:LIT:07{batch}{adopted_seen[batch]:03d}"
            entry["findings"].append(_finding(g, f, local, blind_by, f["screened"]))
            entry["decisions"][blind_ids[f["name"]]] = [
                {
                    "field": "finding",
                    "first": "not reported",
                    "second": "reported",
                    "decision": j["decision"],
                    "value": local,
                    "quote": j["quote"],
                    "where": WHERE,
                    "rule": "A synthetic rule: a cohort the abstract describes is a finding.",
                }
            ]
        else:
            entry["findings"].append(_finding(g, f, final[f["name"]], judge_by, f["screened"]))
            entry["decisions"][final[f["name"]]] = [
                {
                    "field": j["field"],
                    "first": str(f["extract_screened"]),
                    "second": str(f["screened"]),
                    "decision": j["decision"],
                    "value": str(f["screened"]),
                    "quote": j["quote"],
                    "where": WHERE,
                    "rule": "A synthetic rule: the count the abstract states is the one that stands.",
                }
            ]
    return {batch: _json(answer) for batch, answer in sorted(out.items())}


def role_answers(spec: dict, gene: str, scenario: str) -> dict[str, dict[str, list[str]]]:
    g = spec["genes"][gene]
    pmids = sorted(p["pmid"] for p in g["papers"])
    by_pmid = {p["pmid"]: p for p in g["papers"]}
    screen = {f"PMID:{n}": [triage_answer(n, by_pmid[n]["triage"]["screen"])] for n in pmids}
    check_tiers = {n: by_pmid[n]["triage"]["check"] for n in pmids}
    if scenario == "nothing":
        # Every hit excluded by both tiers: the spec's `nothing_triage` replaces the included papers' answers.
        for n, (reason, why) in g["nothing_triage"].items():
            screen[f"PMID:{n}"] = [triage_answer(n, ["excluded", reason, why])]
            check_tiers[n] = ["excluded", reason, why]
    if scenario == "escalation":
        n = g["escalate"]
        check_tiers[n] = ["included", "none", "Synthetic: the abstract does report a human subject."]
    check = {f"PMID:{n}": [triage_answer(n, check_tiers[n])] for n in pmids}
    extract = {k: [v] for k, v in reader_answers(spec, g, "extract").items()}
    blind = {k: [v] for k, v in reader_answers(spec, g, "blind-read").items()}
    judge = {k: [v] for k, v in judge_answers(spec, g).items()}
    if scenario == "broken" and gene == "NKX2-5":
        broken = json.loads(extract["01"][0])
        broken["findings"][0]["count_unit"] = BROKEN_COUNT_UNIT
        extract["01"] = [_json(broken)] * 3  # the attempt and its two retries
    if scenario == "escalation":
        # Triage only: the included set differs from the shadow run's, so no reading is scripted.
        extract, blind, judge = {}, {}, {}
    return {
        "triage-screen": screen,
        "triage-check": check,
        "extract": extract,
        "blind-read": blind,
        "judge": judge,
    }


def site_config(spec: dict, answers: dict[str, dict[str, list[str]]]) -> dict:
    roles = {}
    for role in ATOMIC_ANSWERS:
        roles[role] = {
            "id": f"{role}-fake",
            "kind": "fake",
            "model": spec["models"][role],
            "context_tokens": 1000000,
            "concurrency": 1,
            "settings": {"answers": answers[role]},
        }
    return {"roles": roles}


SCENARIOS = {
    "shadow": ("GATA4", "NKX2-5"),
    "broken": ("GATA4", "NKX2-5"),
    "escalation": ("GATA4",),
    "nothing": ("NKX2-5",),
}


def write_sites(spec: dict, out: Path) -> None:
    yaml = YAML()
    yaml.width = 10**6
    yaml.default_flow_style = False
    site_dir = out / "site"
    site_dir.mkdir(parents=True, exist_ok=True)
    for scenario, genes in SCENARIOS.items():
        for gene in genes:
            config = site_config(spec, role_answers(spec, gene, scenario))
            with (site_dir / f"{scenario}.{gene}.yaml").open("w", encoding="utf-8") as handle:
                handle.write(
                    f"# Synthetic test data ({scenario}, {gene}): generated by generate.py from spec.yaml; do not edit.\n"
                )
                yaml.dump(config, handle)


def write_mixed(spec: dict, out: Path) -> None:
    """`site/mixed.yaml`: both genes' triage answers (PMID keys do not collide) and GATA4's readers
    and judge, each answer repeated three times (the attempt and its two retries). On it GATA4 runs
    the whole chain; NKX2-5's readers receive GATA4's batch `01` answer, which check-batch refuses on
    every attempt, so one gene of two fails on content."""
    a = role_answers(spec, "GATA4", "shadow")
    b = role_answers(spec, "NKX2-5", "shadow")
    answers = {
        role: {**a[role], **b[role]} if role.startswith("triage") else {k: v * 3 for k, v in a[role].items()}
        for role in ATOMIC_ANSWERS
    }
    yaml = YAML()
    yaml.width = 10**6
    yaml.default_flow_style = False
    with (out / "site" / "mixed.yaml").open("w", encoding="utf-8") as handle:
        handle.write(
            "# Synthetic test data (mixed): generated by generate.py from spec.yaml; do not edit.\n"
        )
        yaml.dump(site_config(spec, answers), handle)


def write_nothing(spec: dict, out: Path) -> None:
    """`site/nothing.yaml`: one site for a run of both genes where NKX2-5 has nothing to read. Both genes' triage
    answers (PMID keys do not collide), GATA4's readers and judge once each; NKX2-5 reaches no reader, so its
    batch ids collide with nothing."""
    a = role_answers(spec, "GATA4", "shadow")
    b = role_answers(spec, "NKX2-5", "nothing")
    answers = {role: {**a[role], **b[role]} if role.startswith("triage") else a[role] for role in ATOMIC_ANSWERS}
    yaml = YAML()
    yaml.width = 10**6
    yaml.default_flow_style = False
    with (out / "site" / "nothing.yaml").open("w", encoding="utf-8") as handle:
        handle.write("# Synthetic test data (nothing): generated by generate.py from spec.yaml; do not edit.\n")
        yaml.dump(site_config(spec, answers), handle)


def write_both(spec: dict, out: Path) -> None:
    """`site/both.yaml`: one site for a run in which BOTH genes run the whole chain to a package. The triage answers are
    both genes' (PMID keys do not collide). A reader's or the judge's key is a bare batch id both genes share, so its
    list holds GATA4's answer and then NKX2-5's: a gene's request takes the first, and when `check-batch` refuses it (it
    cites the other gene's PMIDs) the retry takes the second. GATA4's first answer is accepted, so it never reaches the
    second; NKX2-5's first is refused and its retry is accepted. Keys only GATA4 has (batches 02 and 03, the judge) hold
    GATA4's answer alone."""
    a = role_answers(spec, "GATA4", "shadow")
    b = role_answers(spec, "NKX2-5", "shadow")
    answers = {}
    for role in ATOMIC_ANSWERS:
        if role.startswith("triage"):
            answers[role] = {**a[role], **b[role]}
        else:
            answers[role] = {k: a[role][k] + b[role].get(k, []) for k in a[role]}
    yaml = YAML()
    yaml.width = 10**6
    yaml.default_flow_style = False
    with (out / "site" / "both.yaml").open("w", encoding="utf-8") as handle:
        handle.write("# Synthetic test data (both): generated by generate.py from spec.yaml; do not edit.\n")
        yaml.dump(site_config(spec, answers), handle)


def main(spec_path: Path, out: Path) -> None:
    spec = load_spec(spec_path)
    out.mkdir(parents=True, exist_ok=True)
    write_cassette(spec, out)
    write_sites(spec, out)
    write_mixed(spec, out)
    write_nothing(spec, out)
    write_both(spec, out)


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    main(Path(sys.argv[1]), Path(sys.argv[2]))
