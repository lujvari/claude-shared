# Plan 0024 — Narrow the deny-secret-reads hook

**Spec:** specs/0024-narrow-deny-secret-reads.md
**Effort:** small
**Status:** done

## Approach

All in `claude-docker/hooks/deny-secret-reads.py`. The host and every box run it live from this tree, so the work happens in the `.worktrees/0024` worktree on branch `0024-narrow-deny-secret-reads` and lands by fast-forward.

- `is_env_dump`: drop the `echo`/`printf`/`print` branch; `printenv` denies only with no arguments; `export`/`declare`/`typeset` deny only without names (the existing no-names branch, unchanged).
- `nested_reason`: the wrapper trigger set loses `echo`/`printf`, which only fed that branch; `env`/`printenv` stay so `docker exec box env` is still unwrapped.
- `ps_reason`: drop the `PS_ECHO`/`$env:NAME` check and the named-variable halves of the `gci env:NAME` and `GetEnvironmentVariable` checks; keep `gci env:` and `GetEnvironmentVariables()`.
- Delete what becomes unused: `secret_vars`, `BASH_VAR_RE`, `PS_VAR_RE`, `PS_ECHO`, `SECRET_VAR_RE` (grep after the edit confirms no reference is left).
- Docstring bullet 3 and `REASON["env"]` say "the whole process environment". `SAFE_FORMS` is unchanged; it names no blocked-variable form.

## Changes

- `claude-docker/hooks/deny-secret-reads.py` — as above.
- `claude-docker/hooks/test_deny_secret_reads.py`, fake values only:
  - `BashEnv.test_dumps`: drop `printenv GH_TOKEN` and `declare -p GH_TOKEN`, keep the rest.
  - `BashEnv.test_secret_variables` becomes an allow test: the existing echo/printf cases plus `VAR=$(printf %s "$SECRET" | base64 -w0) npm install --package-lock-only`, `export X=$(printf %s "$PAT" | base64)`, `printf '%s' "$TOKEN" > file`, `printenv GH_TOKEN`, `declare -p GH_TOKEN`, `docker exec box echo $GH_TOKEN`.
  - New `BashEnv.test_still_blocked`: `cat .env`, `grep -n X ~/.bashrc`, `env`, `grep -o 'registry=https://[^ ]*' .npmrc`, `grep -o '^[A-Z_]*=' .env`, `jq '.x | keys' ~/.claude.json`; and allowed `sed -E 's/(_authToken|_password)=.*/\1=<redacted>/' .npmrc`.
  - `PowerShell.test_env`: keep `Get-ChildItem env:`, `ls Env:\`, `GetEnvironmentVariables()`; the named cases move to `test_allowed`.
  - `Hook.test_env_reason`: the `env` deny reason says "whole process environment" and not "secret-named".
- `specs/CURRENT.md` (closeout) — a "Secret-read hook" section with the hook's contract.

## Steps

1. Tests first. Proof: `python3 -m unittest discover -s claude-docker/hooks` fails only on the flipped allow cases and the reason test.
2. Hook change. Proof: hooks suite green; `grep -n 'secret_vars\|SECRET_VAR_RE\|PS_ECHO\|_VAR_RE'` in the hook finds nothing.
3. Full proof: hooks and `-s claude-docker/lib` suites green; mutation check (re-add the echo branch → `test_secret_variables` fails).
4. Closeout (plan skill), `specs/CURRENT.md` section, ff-merge to `main`, push, remove the worktree.

## Acceptance Checklist

- [x] REQ-1: named-variable forms allowed in Bash and PowerShell, incl. the lockfile-regen shape. — `BashEnv.test_secret_variables`, `PowerShell.test_allowed` — verified: `BashEnv.test_secret_variables` (12 cases incl. the lockfile-regen, export and redirect shapes) and `PowerShell.test_allowed` pass; re-adding an echo branch fails `test_secret_variables` (mutation check).
- [x] REQ-2: whole-environment dumps still denied, incl. via wrappers. — `BashEnv.test_dumps`, `BashFiles.test_nested_shells`, `PowerShell.test_env` — verified: `BashEnv.test_dumps`, `BashFiles.test_nested_shells` (`docker exec box env`) and `PowerShell.test_env` pass.
- [x] REQ-3: secret file reads, git credential dumps and the `.npmrc` registry grep still denied. — `BashEnv.test_still_blocked`, existing `BashFiles` and `PowerShell.test_files` — verified: `BashEnv.test_still_blocked` (`cat .env`, `grep -n X ~/.bashrc`, `.npmrc` registry grep, `grep -o` and `jq keys` shapes denied; the `.npmrc` sed redaction allowed) and the unchanged `BashFiles`/`PowerShell.test_files` cases pass.
- [x] REQ-4: deny reason and docstring updated. — `Hook.test_env_reason` — verified: `Hook.test_env_reason` passes; docstring bullet and the named-variable note rewritten.
- [x] Tests pass: `python3 -m unittest discover -s claude-docker/hooks` and `-s claude-docker/lib`. — verified: hooks 66 tests OK, lib suite OK.
