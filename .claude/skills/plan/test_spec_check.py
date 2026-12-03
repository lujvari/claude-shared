"""Tests for spec-check.py. Run: python3 -m unittest test_spec_check (from this
directory), or `python3 test_spec_check.py`."""

import contextlib
import importlib.util
import io
import os
import shutil
import tempfile
import unittest

_here = os.path.dirname(os.path.abspath(__file__))
_spec = importlib.util.spec_from_file_location("spec_check", os.path.join(_here, "spec-check.py"))
sc = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(sc)

# The clean pair the 0008 skills produced in the 0008 proof run.
CLEAN_SPEC = """# 0003 — xz x prints B, xz z removed

**Status:** done

## Purpose

Changes what `xz x` prints and removes the `xz z` subcommand, both set by 0001.

## Requirements

- REQ-1: `xz x` SHALL print "B".
- REQ-2: The system SHALL NOT offer a `z` subcommand; `xz z` SHALL NOT print "C".

## Scenarios

### Scenario: x prints B
- **Given** xz is installed
- **When** the user runs `xz x`
- **Then** it prints "B"
"""

CLEAN_PLAN = """# Plan 0003 — xz x prints B, xz z removed

**Spec:** specs/0003-xz.md
**Effort:** simple
**Status:** done

## Changes

- `bin/xz` — `x)` branch prints `B` instead of `A`; `z)` branch removed.

## Acceptance Checklist

- [x] REQ-1: run `xz x` and see it print "B" — verified: ran `xz x`, it printed "B"
- [x] REQ-2: run `xz z` and see it rejected as an unknown subcommand,
  with no "C" printed — waived: no test env for the removed command
"""


def spec(status="approved", reqs=(1, 2, 3), heading="## Requirements", extra=""):
    lines = "".join(f"- REQ-{n}: The system SHALL do {n}.\n" for n in reqs)
    return f"# 0001 — S\n\n**Status:** {status}\n\n## Purpose\n\nP.\n\n{heading}\n\n{lines}{extra}"


def plan(status="approved", items=("- [ ] REQ-1: a", "- [ ] REQ-2: b", "- [ ] REQ-3: c"),
         spec_line="**Spec:** specs/0001-s.md", heading="## Acceptance Checklist"):
    body = "".join(i + "\n" for i in items)
    head = f"{spec_line}\n" if spec_line is not None else ""
    return f"# Plan 0001 — S\n\n{head}**Effort:** simple\n**Status:** {status}\n\n{heading}\n\n{body}"


class Base(unittest.TestCase):
    def setUp(self):
        self.root = tempfile.mkdtemp()
        os.makedirs(os.path.join(self.root, "specs"))
        os.makedirs(os.path.join(self.root, "plans"))

    def tearDown(self):
        shutil.rmtree(self.root)

    def write(self, rel, text):
        data = text.encode("utf-8") if isinstance(text, str) else text
        with open(os.path.join(self.root, rel), "wb") as f:
            f.write(data)

    def run_main(self, *numbers, args=None):
        out, err = io.StringIO(), io.StringIO()
        argv = args if args is not None else ["--root", self.root, *numbers]
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            try:
                code = sc.main(argv)
            except SystemExit as e:
                code = e.code
        self.out, self.err = out.getvalue(), err.getvalue()
        return code

    def findings(self, *numbers):
        code = self.run_main(*numbers)
        return code, [l for l in self.out.splitlines() if ": [" in l]

    def assertFinding(self, lines, path, check, text):
        hits = [l for l in lines if l.startswith(path + ":") and f"[{check}]" in l and text in l]
        self.assertTrue(hits, f"no [{check}] '{text}' finding on {path} in:\n" + "\n".join(lines))


class Status(Base):
    def test_status_with_note(self):
        self.write("specs/0001-s.md", spec())
        self.write("plans/0001-s.md", plan(status="done 2026-11-19. Proven on GitHub"))
        code, lines = self.findings()
        self.assertEqual(code, 1)
        self.assertFinding(lines, "plans/0001-s.md:5", "status", "")

    def test_second_and_missing_status(self):
        self.write("specs/0001-s.md", spec())
        self.write("plans/0001-s.md", plan() + "\n**Status 2026-10-20.** pilot ran.\n")
        self.write("specs/0002-t.md", "# 0002 — T\n\n## Requirements\n\n- REQ-1: x.\n")
        code, lines = self.findings()
        self.assertFinding(lines, "plans/0001-s.md", "status", "more than one")
        self.assertFinding(lines, "specs/0002-t.md", "status", "no Status line")

    def test_prose_label_is_not_status(self):
        self.write("specs/0001-s.md", spec())
        self.write("plans/0001-s.md", plan() + "\n**Status workflow** (`tdm_status.py`) runs.\n"
                   "\n**Statuses** vary.\n\n**Status-page workflow** too.\n\n**Status_code** 200.\n")
        code, lines = self.findings()
        self.assertEqual(code, 0, "\n".join(lines))

    def test_colon_label_is_second_status(self):
        self.write("specs/0001-s.md", spec())
        for extra in ("**Status after review:** done", "**Status update 2026-10-20:** pilot ran."):
            with self.subTest(extra=extra):
                self.write("plans/0001-s.md", plan() + "\n" + extra + "\n")
                _, lines = self.findings()
                self.assertFinding(lines, "plans/0001-s.md", "status", "more than one")

    def test_misformatted_label_is_status(self):
        for line in ("**Status**: draft", "**Status update:** done", "**Status (v2):** draft"):
            with self.subTest(line=line):
                self.write("specs/0001-s.md", spec().replace("**Status:** approved", line))
                self.write("plans/0001-s.md", plan())
                _, lines = self.findings()
                self.assertFinding(lines, "specs/0001-s.md:3", "status", "exactly")


class Pairing(Base):
    def test_requirement_without_item(self):
        self.write("specs/0001-s.md", spec())
        self.write("plans/0001-s.md", plan(items=("- [ ] REQ-1: a", "- [ ] REQ-3: c")))
        code, lines = self.findings()
        self.assertEqual(code, 1)
        self.assertFinding(lines, "specs/0001-s.md", "pairing", "REQ-2")
        self.assertEqual(len(lines), 1)

    def test_unknown_id(self):
        self.write("specs/0001-s.md", spec())
        self.write("plans/0001-s.md", plan(items=("- [ ] REQ-1, REQ-2: a", "- [ ] REQ-3: c", "- [ ] REQ-4: d")))
        code, lines = self.findings()
        self.assertFinding(lines, "plans/0001-s.md", "pairing", "REQ-4")
        self.assertEqual(len(lines), 1)

    def test_spec_reference_broken(self):
        self.write("plans/0001-s.md", plan(spec_line=None))
        self.write("plans/0002-t.md", plan(spec_line="**Spec:** specs/0002-gone.md").replace("0001", "0002"))
        code, lines = self.findings()
        self.assertFinding(lines, "plans/0001-s.md", "pairing", "no **Spec:** line")
        self.assertFinding(lines, "plans/0002-t.md", "pairing", "specs/0002-gone.md")

    def test_unrecognised_sections(self):
        self.write("specs/0001-s.md", spec(heading="## Requirements (v2)"))
        self.write("plans/0001-s.md", plan(heading="## Acceptance checklist"))
        code, lines = self.findings()
        self.assertFinding(lines, "specs/0001-s.md", "pairing", "no requirements")
        self.assertFinding(lines, "plans/0001-s.md", "pairing", "no acceptance items")

    def test_spec_none(self):
        self.write("plans/0001-s.md", plan(spec_line="**Spec:** none", items=("- [ ] Tests pass",)))
        code, lines = self.findings()
        self.assertEqual((code, lines), (0, []))

    def test_spec_line_suffix(self):
        for line in ("**Spec:** `specs/0001-s.md` (v2)", "**Spec:** specs/0001-s.md (v2)"):
            with self.subTest(line=line):
                self.write("specs/0001-s.md", spec())
                self.write("plans/0001-s.md", plan(spec_line=line))
                code, lines = self.findings()
                self.assertEqual((code, lines), (0, []))

    def test_spec_line_suffix_broken(self):
        self.write("plans/0001-s.md", plan(spec_line="**Spec:** `specs/0001-gone.md` (v2)"))
        code, lines = self.findings()
        self.assertFinding(lines, "plans/0001-s.md", "pairing",
                           "names specs/0001-gone.md, which is not a spec here")

    def test_spec_none_with_reason(self):
        self.write("plans/0001-s.md", plan(spec_line="**Spec:** none (no behavior change)",
                                           items=("- [ ] Tests pass",)))
        code, lines = self.findings()
        self.assertEqual((code, lines), (0, []))

    def test_spec_line_empty(self):
        self.write("plans/0001-s.md", plan(spec_line="**Spec:**"))
        code, lines = self.findings()
        self.assertFinding(lines, "plans/0001-s.md", "pairing", "not a spec here")

    def test_fence_is_not_read(self):
        fence = "\n````markdown\n```\n- REQ-9: inside a fence.\n**Status:** draft\n```\n````\n"
        self.write("specs/0001-s.md", spec(reqs=(1,), extra=fence))
        self.write("plans/0001-s.md", plan(items=("- [ ] REQ-1: a",)))
        code, lines = self.findings()
        self.assertEqual((code, lines), (0, []))


class Done(Base):
    def test_open_box_and_nested(self):
        self.write("specs/0001-s.md", spec(status="done", reqs=(1, 2)))
        self.write("plans/0001-s.md", plan(status="done", items=(
            "- [x] REQ-1: a — verified: ran it",
            "  - [ ] sub-step",
            "- [ ] REQ-2: b",
        )))
        code, lines = self.findings()
        self.assertFinding(lines, "plans/0001-s.md:11", "done", "unticked")
        self.assertFinding(lines, "plans/0001-s.md:10", "pairing", "indented checkbox")

    def test_marker_on_continuation_line(self):
        self.write("specs/0001-s.md", spec(status="done", reqs=(1,)))
        self.write("plans/0001-s.md", plan(status="done", items=(
            "- [x] REQ-1: run the thing and check",
            "  the output carefully",
            "  — verified: printed B",
        )))
        code, lines = self.findings()
        self.assertEqual((code, lines), (0, []))

    def test_no_proof_and_draft_spec(self):
        self.write("specs/0001-s.md", spec(status="draft", reqs=(1,)))
        self.write("plans/0001-s.md", plan(status="done", items=("- [X] REQ-1: a",)))
        code, lines = self.findings()
        self.assertFinding(lines, "plans/0001-s.md:9", "done", "no proof")
        self.assertFinding(lines, "plans/0001-s.md", "done", "not done")

    def test_orphan_done_spec(self):
        self.write("specs/0001-s.md", spec(status="done", reqs=(1,)))
        self.write("plans/0001-s.md", plan(items=("- [ ] REQ-1: a",)))
        code, lines = self.findings()
        self.assertFinding(lines, "specs/0001-s.md", "done", "no done plan")


class Runs(Base):
    def test_clean_pair(self):
        self.write("specs/0003-xz.md", CLEAN_SPEC)
        self.write("plans/0003-xz.md", CLEAN_PLAN)
        code, lines = self.findings("0003")
        self.assertEqual((code, lines), (0, []))
        self.assertIn("0 findings", self.out)

    def test_legacy_project(self):
        self.write("specs/0001-old.md", spec(status="implemented (v2)", reqs=(1,)))
        self.write("plans/0001-old.md", plan(status="steps 1-7 done", items=("- [ ] REQ-1: a",))
                   .replace("specs/0001-s.md", "specs/0001-old.md"))
        self.write("specs/0003-xz.md", CLEAN_SPEC)
        self.write("plans/0003-xz.md", CLEAN_PLAN)
        self.assertEqual(self.findings("0003"), (0, []))
        code, lines = self.findings()
        self.assertEqual(code, 1)
        self.assertTrue(lines)
        self.assertTrue(all("/0001-" in l for l in lines), lines)

    def test_raw_bytes_crlf_and_em_dash(self):
        self.write("specs/0003-xz.md", CLEAN_SPEC.replace("\n", "\r\n").encode("utf-8"))
        self.write("plans/0003-xz.md", CLEAN_PLAN.replace("\n", "\r\n").encode("utf-8"))
        self.assertEqual(self.findings(), (0, []))

    def test_unknown_number(self):
        self.write("specs/0003-xz.md", CLEAN_SPEC)
        self.write("plans/0003-xz.md", CLEAN_PLAN)
        self.assertEqual(self.run_main("0042"), 2)
        self.assertIn("0042", self.err)

    def test_usage_error(self):
        self.assertEqual(self.run_main(args=["--root", self.root, "not-a-number"]), 2)
        self.assertEqual(self.run_main(args=["--bogus"]), 2)

    def test_no_dirs(self):
        empty = tempfile.mkdtemp()
        try:
            self.assertEqual(self.run_main(args=["--root", empty]), 2)
        finally:
            shutil.rmtree(empty)

    def test_internal_error_exits_2(self):
        self.write("specs/0001-s.md", b"\xff\xfe not utf-8")
        self.assertEqual(self.run_main(), 2)
        self.assertTrue(self.err)

    def test_read_only(self):
        self.write("specs/0001-s.md", spec(status="done", reqs=(1,)))
        self.write("plans/0001-s.md", plan(status="done 2026", items=("- [ ] REQ-2: a",)))
        before = {}
        for d in ("specs", "plans"):
            for name in os.listdir(os.path.join(self.root, d)):
                p = os.path.join(self.root, d, name)
                with open(p, "rb") as f:
                    before[p] = (f.read(), os.stat(p).st_mtime_ns)
        self.run_main()
        for p, (data, mtime) in before.items():
            with open(p, "rb") as f:
                self.assertEqual(f.read(), data)
            self.assertEqual(os.stat(p).st_mtime_ns, mtime)
        self.assertEqual(sorted(before), sorted(
            os.path.join(self.root, d, n) for d in ("specs", "plans")
            for n in os.listdir(os.path.join(self.root, d))))


class Tests(Base):
    """[tests]: backticked test names in a checklist must exist (spec 0021)."""

    def setup_pair(self, item, status="approved"):
        self.write("specs/0001-s.md", spec(status=status, reqs=(1,)))
        proof = " — verified: ran it" if status == "done" else ""
        box = "x" if status == "done" else " "
        self.write("plans/0001-s.md", plan(status=status, items=(f"- [{box}] REQ-1: {item}{proof}",)))

    def write_py(self, rel, text):
        os.makedirs(os.path.dirname(os.path.join(self.root, rel)), exist_ok=True)
        self.write(rel, text)

    def test_missing_test_reported(self):
        self.setup_pair("`test_login_redirects` passes")
        code, lines = self.findings()
        self.assertEqual(code, 1)
        self.assertFinding(lines, "plans/0001-s.md:9", "tests", "test_login_redirects")

    def test_async_and_node_id(self):
        self.setup_pair("`tests/test_api.py::test_fetch` passes")
        self.write_py("tests/test_api.py", "import asyncio\n\nasync def test_fetch(client):\n    pass\n")
        self.assertEqual(self.findings(), (0, []))

    def test_wildcard_matched(self):
        self.setup_pair("`test_parse_*` pass")
        self.write_py("tests/test_parse.py", "class T:\n    def test_parse_empty(self):\n        pass\n")
        self.assertEqual(self.findings(), (0, []))

    def test_wildcard_unmatched(self):
        self.setup_pair("`test_parse_*` pass")
        self.write_py("tests/test_other.py", "def test_render():\n    pass\n")
        code, lines = self.findings()
        self.assertEqual(code, 1)
        self.assertFinding(lines, "plans/0001-s.md", "tests", "test_parse_*")

    def test_vendored_copy_ignored(self):
        self.setup_pair("`test_x` passes")
        self.write_py("node_modules/pkg/test_x.py", "def test_x():\n    pass\n")
        code, lines = self.findings()
        self.assertFinding(lines, "plans/0001-s.md", "tests", "test_x")

    def test_done_plan_skipped_in_sweep(self):
        self.setup_pair("`test_renamed` passes", status="done")
        self.assertEqual(self.findings(), (0, []))

    def test_done_plan_checked_by_number(self):
        self.setup_pair("`test_renamed` passes", status="done")
        code, lines = self.findings("0001")
        self.assertEqual(code, 1)
        self.assertFinding(lines, "plans/0001-s.md", "tests", "test_renamed")

    def test_non_test_backticks_ignored(self):
        self.setup_pair("run `test_spec_check.py` and `xz x`, see `testing` pass")
        self.assertEqual(self.findings(), (0, []))


if __name__ == "__main__":
    unittest.main()
