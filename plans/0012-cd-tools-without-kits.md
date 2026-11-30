# Plan 0012 — cd-tools without kits

**Spec:** specs/0012-cd-tools-without-kits.md
**Effort:** simple
**Status:** done

## Changes

- `claude-docker/launchers/cd-tools` — drop the `laslo/kits` `cd_workspace` call and `$kits`; the header says kit work routes to cd-kits, and work that spans both repos uses `+laslo/kits`.
- `claude-docker/launchers/cd-kits` — header: it no longer shares a checkout with cd-tools by default.
- `claude-docker/launchers/README.md` — the paragraph on the shared kits checkout, and the `cd-tools` example of a multi-tree launcher. cd-tools stays an example only through cd-stage's shared claude-shared checkout.
- `specs/CURRENT.md` — the cd-kits line (0005) and a cd-tools line (0011).

## Acceptance Checklist

- [x] REQ-1/REQ-2: build a scratch dev root holding a copy of the launchers, a `run.sh` stub that echoes its args, and empty `tools/claude-shared` and `laslo/kits` dirs. Then `cd-tools -- --continue` prints `--claude-auth --tools --gh <dev>/tools/claude-shared -- --continue`, and `cd-tools +laslo/kits` passes `+laslo/kits` after the workspace. run.sh's existing `+PATH` handling (`run.sh:485`) mounts it second. — verified: `--claude-auth --tools --gh <dev>/tools/claude-shared -- --continue` and `... <dev>/tools/claude-shared +laslo/kits`; cd-kits unchanged (`--claude-auth --gh <dev>/laslo/kits`).
- [x] REQ-3: `grep -n kits` over cd-tools, cd-kits and README shows no default kits mount and no shared-checkout claim; `bash -n` on both launchers. — verified.
- [x] Live: the host pulls; then in `cd-tools`, `ls /workspaces` shows only `claude-shared`. — verified: `ls /workspaces` is `claude-shared`, `AGENT_BUS_SELF=tools.claude-shared`.
