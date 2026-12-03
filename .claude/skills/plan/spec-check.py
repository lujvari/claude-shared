#!/usr/bin/env python3
"""spec-check: read-only bookkeeping check for numbered specs and plans.

Usage (from the project root; `python3`, or `python` on Windows):

    spec-check.py [--root DIR] [NNNN ...]

With no numbers it checks every specs/NNNN-*.md and plans/NNNN-*.md. With numbers
it reports only on those numbers' records, still resolving references to others.

Prints one `<path>:<line>: [<check>] <message>` per finding, then a count line.
Checks: [status] the Status line; [pairing] Spec reference, sections, REQ
coverage; [done] consistency of done records; [tests] every backticked `test_*`
name in a checklist has a Python `def test_*` under the root (plans named by
number, or in a full run those not done or dropped; spec 0021). Exit 0 clean,
1 findings, 2 usage or internal error (reason on stderr). Never writes a file.

The format it checks is defined by the spec and plan skills (spec 0008).
Tests: test_spec_check.py beside this file.
"""

import argparse
import os
import re
import sys

WORDS = ("draft", "approved", "done", "dropped")
RECORD = re.compile(r"^(\d{4})-.*\.md$")
STATUS_LINE = re.compile(r"^\*\*Status(?![\s\-/_]*[^\W\d_])|^\*\*Status[^*]*(?::\*\*|\*\*:)")
STATUS_OK = re.compile(r"^\*\*Status:\*\* (draft|approved|done|dropped)$")
SPEC_LINE = re.compile(r"^\*\*Spec:\*\*\s*(.*)$")
SPEC_PATH = re.compile(r"`([^`]+)`")
REQ_DEF = re.compile(r"^- (REQ-\d+):(\s|$)")
ITEM = re.compile(r"^- \[( |x|X)\] (.*)$")
NESTED_BOX = re.compile(r"^\s+- \[( |x|X)\]")
ITEM_IDS = re.compile(r"^(REQ-\d+(?:,\s*REQ-\d+)*):(\s|$)")
PROOF = re.compile(r" — (verified|waived):(\s|$)")
FENCE = re.compile(r"^ {0,3}(`{3,}|~{3,})")
TEST_NAME = re.compile(r"`(?:[^`\s]*::)?(test_\w+\*?)`")
TEST_DEF = re.compile(r"^\s*(?:async\s+)?def\s+(test_\w+)\s*\(", re.M)
SKIP_DIRS = {".git", "node_modules", ".runs", ".venv", "venv", "site-packages",
             "__pycache__", ".tox", ".mypy_cache", ".pytest_cache"}


class UsageError(Exception):
    pass


def read_lines(path):
    with open(path, "rb") as f:
        text = f.read().decode("utf-8")
    return [line.rstrip("\r") for line in text.split("\n")]


def unfenced(lines):
    """Yield (lineno, line) outside fenced code blocks (CommonMark closing rule)."""
    fence = None
    for n, line in enumerate(lines, 1):
        m = FENCE.match(line)
        if fence is None:
            if m:
                fence = m.group(1)
                continue
            yield n, line
        elif m and m.group(1)[0] == fence[0] and len(m.group(1)) >= len(fence) \
                and line.strip() == m.group(1):
            fence = None


class Record:
    def __init__(self, root, rel):
        self.rel = rel
        self.number = RECORD.match(os.path.basename(rel)).group(1)
        self.status_lines = []      # (lineno, line)
        self.spec_ref = None        # (lineno, value) for plans
        self.reqs = {}              # REQ id -> lineno
        self.has_req_section = False
        self.items = []             # dicts: line, ticked, text
        self.has_items_section = False
        self.nested = []            # linenos of indented checkboxes
        self.parse(read_lines(os.path.join(root, rel)))

    @property
    def status(self):
        if len(self.status_lines) == 1:
            m = STATUS_OK.match(self.status_lines[0][1].rstrip())
            if m:
                return m.group(1)
        return None

    def parse(self, lines):
        section = None
        current = None
        for n, line in unfenced(lines):
            if line.startswith("## "):
                section = line.rstrip()
                current = None
                self.has_req_section |= section == "## Requirements"
                self.has_items_section |= section == "## Acceptance Checklist"
                continue
            if STATUS_LINE.match(line):
                self.status_lines.append((n, line))
            m = SPEC_LINE.match(line)
            if m and self.spec_ref is None:
                q = SPEC_PATH.search(m.group(1))
                words = m.group(1).split()
                self.spec_ref = (n, q.group(1).strip() if q else (words[0] if words else ""))
            if section == "## Requirements":
                m = REQ_DEF.match(line)
                if m:
                    self.reqs.setdefault(m.group(1), n)
            elif section == "## Acceptance Checklist":
                m = ITEM.match(line)
                if m:
                    current = {"line": n, "ticked": m.group(1) != " ", "text": m.group(2)}
                    self.items.append(current)
                elif NESTED_BOX.match(line):
                    self.nested.append(n)
                elif line[:1] in (" ", "\t") and line.strip() and current is not None:
                    current["text"] += " " + line.strip()
                elif line.strip():
                    current = None


def load(root):
    specs, plans = {}, {}
    found = False
    for kind, store in (("specs", specs), ("plans", plans)):
        d = os.path.join(root, kind)
        if not os.path.isdir(d):
            continue
        found = True
        for name in sorted(os.listdir(d)):
            if RECORD.match(name) and os.path.isfile(os.path.join(d, name)):
                rel = f"{kind}/{name}"
                store[rel] = Record(root, rel)
    if not found:
        raise UsageError(f"no specs/ or plans/ under {root}")
    return specs, plans


def test_defs(root):
    """Names of every Python test function under root, skipping SKIP_DIRS."""
    names = set()
    for dirpath, dirnames, filenames in os.walk(root):
        dirnames[:] = [d for d in dirnames if d not in SKIP_DIRS]
        for name in filenames:
            if name.endswith(".py"):
                with open(os.path.join(dirpath, name), encoding="utf-8", errors="replace") as f:
                    names.update(TEST_DEF.findall(f.read()))
    return names


def check(root, numbers=None):
    """Return findings as (path, line, check, message), filtered to `numbers`."""
    specs, plans = load(root)
    findings = []

    for rec in list(specs.values()) + list(plans.values()):
        if not rec.status_lines:
            findings.append((rec.rel, 1, "status", "no Status line"))
        elif len(rec.status_lines) > 1:
            others = ", ".join(str(n) for n, _ in rec.status_lines[1:])
            findings.append((rec.rel, rec.status_lines[0][0], "status",
                             f"more than one Status line (also line {others})"))
        elif rec.status is None:
            n, line = rec.status_lines[0]
            findings.append((rec.rel, n, "status",
                             f"Status must be exactly '**Status:** <word>', word one of "
                             f"{'|'.join(WORDS)}; found {line.strip()!r}"))

    for rec in specs.values():
        if not rec.reqs:
            findings.append((rec.rel, 1, "pairing", "no requirements under '## Requirements'"))

    named = {}  # spec rel -> plans naming it
    for rec in plans.values():
        if not rec.items:
            findings.append((rec.rel, 1, "pairing",
                             "no acceptance items under '## Acceptance Checklist'"))
        for n in rec.nested:
            findings.append((rec.rel, n, "pairing",
                             "indented checkbox: acceptance items must be top-level"))
        spec = None
        if rec.spec_ref is None:
            findings.append((rec.rel, 1, "pairing", "no **Spec:** line"))
        elif rec.spec_ref[1] != "none":
            ref = os.path.normpath(rec.spec_ref[1]).replace(os.sep, "/")
            spec = specs.get(ref)
            if spec is None:
                findings.append((rec.rel, rec.spec_ref[0], "pairing",
                                 f"**Spec:** names {rec.spec_ref[1]}, which is not a spec here"))
            else:
                named.setdefault(spec.rel, []).append(rec)

        covered = {}
        for item in rec.items:
            m = ITEM_IDS.match(item["text"])
            for rid in re.split(r",\s*", m.group(1)) if m else ():
                covered.setdefault(rid, item["line"])
        if spec is not None:
            for rid, line in spec.reqs.items():
                if rid not in covered:
                    findings.append((spec.rel, line, "pairing",
                                     f"{rid} starts no acceptance item in {rec.rel}"))
            for rid, line in covered.items():
                if rid not in spec.reqs:
                    findings.append((rec.rel, line, "pairing",
                                     f"{rid} is not defined in {spec.rel}"))

        if rec.status == "done":
            for item in rec.items:
                if not item["ticked"]:
                    findings.append((rec.rel, item["line"], "done",
                                     "unticked acceptance item in a done plan"))
                elif not PROOF.search(item["text"]):
                    findings.append((rec.rel, item["line"], "done",
                                     "ticked item has no proof ('— verified:' or '— waived:')"))
            if spec is not None and spec.status != "done":
                findings.append((rec.rel, rec.spec_ref[0], "done",
                                 f"plan is done but {spec.rel} is not done"))

    wanted = []  # (plan rel, item line, test name)
    for rec in plans.values():
        if rec.number in (numbers or ()) or (not numbers and rec.status not in ("done", "dropped")):
            for item in rec.items:
                wanted += [(rec.rel, item["line"], t) for t in TEST_NAME.findall(item["text"])]
    if wanted:
        defs = test_defs(root)
        for rel, line, name in wanted:
            found = (any(d.startswith(name[:-1]) for d in defs) if name.endswith("*")
                     else name in defs)
            if not found:
                findings.append((rel, line, "tests",
                                 f"{name} matches no `def {name.rstrip('*')}` under the root"))

    for rec in specs.values():
        if rec.status == "done" and not any(p.status == "done" for p in named.get(rec.rel, ())):
            findings.append((rec.rel, rec.status_lines[0][0], "done",
                             "spec is done, but no done plan names it"))

    if numbers:
        present = {r.number for r in list(specs.values()) + list(plans.values())}
        missing = [n for n in numbers if n not in present]
        if missing:
            raise UsageError(f"no spec or plan numbered {', '.join(missing)}")
        findings = [f for f in findings
                    if RECORD.match(os.path.basename(f[0])).group(1) in numbers]
    return sorted(set(findings))


def main(argv=None):
    parser = argparse.ArgumentParser(prog="spec-check", description=__doc__.split("\n")[0])
    parser.add_argument("--root", default=".", help="project root (default: cwd)")
    parser.add_argument("numbers", nargs="*", help="change numbers, e.g. 0008")
    args = parser.parse_args(argv)
    for n in args.numbers:
        if not re.fullmatch(r"\d{1,4}", n):
            parser.error(f"not a change number: {n!r}")
    numbers = [n.zfill(4) for n in args.numbers]
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(errors="replace")
    try:
        findings = check(args.root, numbers)
    except UsageError as e:
        print(f"spec-check: {e}", file=sys.stderr)
        return 2
    except Exception as e:  # any crash must not look like "findings"
        print(f"spec-check: internal error: {e!r}", file=sys.stderr)
        return 2
    for path, line, kind, message in findings:
        print(f"{path}:{line}: [{kind}] {message}")
    print(f"{len(findings)} finding{'' if len(findings) == 1 else 's'}")
    return 1 if findings else 0


if __name__ == "__main__":
    sys.exit(main())
