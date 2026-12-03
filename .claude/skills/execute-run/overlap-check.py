#!/usr/bin/env python3
"""overlap-check: fail when staged additions copy a confidential input verbatim.

    overlap-check.py [--window N] <worktree> <input> [<input> ...]

Inputs are files or directories (read recursively). The check fails when any
N-word window (default 25) of an input appears in the lines the worktree's
index adds (`git diff --cached`). That catches pasted transcript text that a
filename guard misses.

Words are runs of letters, lower-cased; digits and punctuation are ignored, so
subtitle timestamps and re-punctuation don't hide a copy. A speaker label or tag
inside every cue can still split windows; it is a best-effort check, not proof.

Output names files and line numbers only, never the matched text: the caller
(execute-run's orchestrator) must not read confidential inputs.
Exit: 0 clean, 1 overlap found, 2 usage or git error.
"""

import argparse
import os
import re
import subprocess
import sys

WORD_RE = re.compile(r"[^\W\d_]+")


def words(text):
    return [w.lower() for w in WORD_RE.findall(text)]


def input_files(paths):
    for p in paths:
        if os.path.isdir(p):
            for d, _, names in os.walk(p):
                for n in sorted(names):
                    yield os.path.join(d, n)
        else:
            yield p


def read_text(path):
    try:
        with open(path, "rb") as f:
            raw = f.read()
    except OSError as e:
        sys.exit(f"overlap-check: cannot read input {path}: {e.strerror}")
    if b"\0" in raw[:4096]:
        return None  # binary; can't be pasted as text
    return raw.decode("utf-8", errors="replace")


def windows(path, n):
    text = read_text(path)
    if text is None:
        return set()
    w = words(text)
    return {tuple(w[i:i + n]) for i in range(len(w) - n + 1)}


def staged_additions(worktree):
    """{path: [(line number, text)]} for the lines the index adds."""
    try:
        out = subprocess.run(
            ["git", "-C", worktree, "diff", "--cached", "--no-color", "--no-ext-diff",
             "-U0", "--text"],
            capture_output=True, check=True).stdout.decode("utf-8", errors="replace")
    except (OSError, subprocess.CalledProcessError) as e:
        sys.exit(f"overlap-check: git diff failed in {worktree}: {e}")
    added, path, lineno = {}, None, 0
    for line in out.splitlines():
        if line.startswith("+++ "):
            path = line[6:] if line.startswith("+++ b/") else None
        elif line.startswith("@@"):
            m = re.search(r"\+(\d+)", line)
            lineno = int(m.group(1)) if m else 0
        elif line.startswith("+") and path:
            added.setdefault(path, []).append((lineno, line[1:]))
            lineno += 1
    return added


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--window", type=int, default=25)
    ap.add_argument("worktree")
    ap.add_argument("inputs", nargs="+")
    args = ap.parse_args()
    n = args.window
    sources = {f: windows(f, n) for f in input_files(args.inputs)}
    hits = []
    for path, lines in staged_additions(args.worktree).items():
        # Join the file's added lines so a copy wrapped across lines still matches,
        # remembering which line each word came from.
        seq, origin = [], []
        for lineno, text in lines:
            w = words(text)
            seq += w
            origin += [lineno] * len(w)
        for i in range(len(seq) - n + 1):
            win = tuple(seq[i:i + n])
            for src, wins in sources.items():
                if win in wins:
                    hits.append((path, origin[i], src))
                    break
    if not hits:
        print(f"overlap-check: clean ({len(sources)} inputs, window {n})")
        return 0
    seen = set()
    for path, lineno, src in hits:
        if (path, src) not in seen:
            seen.add((path, src))
            count = sum(1 for h in hits if h[0] == path and h[2] == src)
            print(f"overlap-check: {path}:{lineno} copies {count} window(s) of {n} words "
                  f"verbatim from {src}")
    return 1


if __name__ == "__main__":
    sys.exit(main())
