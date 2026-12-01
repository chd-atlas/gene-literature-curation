#!/usr/bin/env python3
"""Fail when the README's step table and the pipeline's process labels disagree.

The README holds one table between `<!-- steps:start -->` and `<!-- steps:end -->`. Its columns
named `Process`, `Tier`, `Tier label` and `network` are compared, per process, with what
`modules/local/*/main.nf` declares:

  * the process name (a module with no row, and a row with no module, are each a difference);
  * the tier label: every `label` of the process except `process_single` (the resource label most
    processes carry) and `network`; `-` in the table means none, several are written side by side;
  * `network`: `yes` in the table when the process carries the `network` label, `no` otherwise;
  * the class of the `Tier` cell, derived from the labels: `tier_capable` gives `Capable model`;
    `tier_local`, `local_model_big` and `cluster_ssh` give `Local model`; the `network` label with
    no tier label gives a cell that starts with `Code + fetch` (the parenthesis after it, naming the
    services, is prose and is not checked); no tier label and no network gives `Code`.

Usage: check_step_table.py [--root DIR]     (DIR holds README.md and modules/; default: this repository)
Exit: 0 the table matches; 1 it differs (every differing row is named); 2 the input cannot be read
(no markers, no table, an unparseable row, no module found). Never 0 on an empty table or no module.

What the module parser reads, and what it does not: it drops everything after a `//` on a line, then takes the lines that
start with `process NAME {` and `label '<literal>'`. So a `/* ... */` comment is read as code (a `label` or `process` line
inside one counts), a second label on the same line as another (`label 'a'; label 'b'`) is not seen, and a label that is not a
quoted literal (`label params.x`) is not seen. A `//` inside a string cuts that line short. No process or label line does any of these today.

Standard library only. Run once under Python 3.9.25 (`uvx --python 3.9`, 2026-11-30): the check exited 0 ("24 processes,
README table and modules agree") and tests/test_check_step_table.py ran 6 tests, OK. CI runs 3.12.
"""
import argparse
import re
import sys
from pathlib import Path

START, END = "<!-- steps:start -->", "<!-- steps:end -->"
RESOURCE_LABEL, NETWORK_LABEL = "process_single", "network"
CAPABLE_LABELS, LOCAL_LABELS = ("tier_capable",), ("tier_local", "local_model_big", "cluster_ssh")


class Unreadable(Exception):
    pass


def read_modules(root):
    """{process: (tier labels, has network)} from modules/local/*/main.nf."""
    found = {}
    files = sorted(Path(root, "modules", "local").glob("*/main.nf"))
    if not files:
        raise Unreadable("no modules/local/*/main.nf under %s" % root)
    for path in files:
        text = "\n".join(line.split("//")[0] for line in path.read_text().splitlines())
        names = re.findall(r"^process\s+(\w+)\s*\{", text, re.M)
        if len(names) != 1:
            raise Unreadable("%s declares %d processes, expected 1" % (path, len(names)))
        labels = re.findall(r"^\s*label\s+['\"]([^'\"]+)['\"]", text, re.M)
        tier = tuple(sorted(l for l in labels if l not in (RESOURCE_LABEL, NETWORK_LABEL)))
        if names[0] in found:
            raise Unreadable("process %s is declared twice" % names[0])
        found[names[0]] = (tier, NETWORK_LABEL in labels)
    return found


def tier_class(tier, net):
    """The class the Tier cell of a process with these tier labels and network must have."""
    if any(label in CAPABLE_LABELS for label in tier):
        return "Capable model"
    if any(label in LOCAL_LABELS for label in tier):
        return "Local model"
    return "Code + fetch" if net else "Code"


def tier_cell_matches(cell, expected):
    return cell.startswith(expected) if expected == "Code + fetch" else cell == expected


def cells(line):
    return [c.strip() for c in line.strip().strip("|").split("|")]


def read_table(root):
    """{process: (tier labels, has network, Tier cell)} from the README's marked table."""
    text = Path(root, "README.md").read_text()
    if text.count(START) != 1 or text.count(END) != 1 or text.index(START) > text.index(END):
        raise Unreadable("README.md needs exactly one %s followed by one %s" % (START, END))
    block = text.split(START)[1].split(END)[0]
    rows = [l for l in block.splitlines() if l.strip().startswith("|")]
    if len(rows) < 3:
        raise Unreadable("the table between the markers has no data rows")
    header = [h.lower() for h in cells(rows[0])]
    for need in ("process", "tier", "tier label", "network"):
        if need not in header:
            raise Unreadable("the table has no column named %r" % need)
    col = {name: header.index(name) for name in ("process", "tier", "tier label", "network")}
    table = {}
    for line in rows[2:]:  # rows[1] is the |---| rule
        row = cells(line)
        if len(row) != len(header):
            raise Unreadable("row has %d cells, header has %d: %s" % (len(row), len(header), line.strip()))
        names = re.findall(r"`(\w+)`", row[col["process"]])
        if len(names) != 1:
            raise Unreadable("the process cell needs exactly one `NAME`: %s" % line.strip())
        tier = row[col["tier label"]]
        labels = tuple(sorted(re.findall(r"`([^`]+)`", tier)))
        if tier not in ("-", "—") and (not labels or re.sub(r"[`\s,]", "", tier) != "".join(labels)):
            raise Unreadable("the tier label cell is `-` or backticked labels: %s" % line.strip())
        net = row[col["network"]].lower()
        if net not in ("yes", "no"):
            raise Unreadable("the network cell is yes or no: %s" % line.strip())
        if names[0] in table:
            raise Unreadable("process %s has two rows" % names[0])
        table[names[0]] = (labels, net == "yes", row[col["tier"]])
    return table


def fmt(entry):
    tier, net = entry[0], entry[1]
    return "tier label %s, network %s" % (" ".join(tier) or "-", "yes" if net else "no")


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--root", default=str(Path(__file__).resolve().parent.parent))
    args = ap.parse_args(argv)
    try:
        modules, table = read_modules(args.root), read_table(args.root)
    except (Unreadable, OSError) as err:
        print("check_step_table: %s" % err, file=sys.stderr)
        return 2
    problems = []
    for name in sorted(set(modules) | set(table)):
        if name not in table:
            problems.append("%s: the module exists (%s) but the README table has no row" % (name, fmt(modules[name])))
        elif name not in modules:
            problems.append("%s: the README table has a row (%s) but no module declares it" % (name, fmt(table[name])))
        elif modules[name] != table[name][:2]:
            problems.append("%s: the module has %s; the README says %s" % (name, fmt(modules[name]), fmt(table[name])))
        else:
            expected = tier_class(*modules[name])
            if not tier_cell_matches(table[name][2], expected):
                problems.append("%s: the Tier cell reads %r; the labels give %r" % (name, table[name][2], expected))
    for p in problems:
        print("check_step_table: " + p, file=sys.stderr)
    if problems:
        return 1
    print("check_step_table: %d processes, README table and modules agree" % len(modules))
    return 0


if __name__ == "__main__":
    sys.exit(main())
