# Plan 0025 — run.sh never exits silently

**Spec:** specs/0025-run-sh-no-silent-exit.md

**Status:** done

## Steps

1. `claude-docker/run.sh`: after `set -euo pipefail`, add `set -E` and an `ERR` trap printing `claude-docker: run.sh line $LINENO: '$BASH_COMMAND' failed (rc=$rc)` to stderr. Proof: `bash -n run.sh`.
2. Proof of REQ-1: a scratch copy of the first lines of `run.sh` plus a failing `grep -q` prints the line and exits 1; same for a failing function and a failing `x=$(false)`.
3. Proof of REQ-2: `run.sh --help` exits 0 with no trap line.
4. `OPEN.md`: drop the "silent exit" item. Spec and plan to done.

## Acceptance

- [x] REQ-1 proven by step 2
- [x] REQ-2 proven by step 3
- [ ] Original WSL case — waived: owner policy, fix on first failure in use (it now names itself)
