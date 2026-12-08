# Plan 0018 — family-board MCP only in the cd-dev box

**Spec:** specs/0018-family-board-dev-only.md
**Effort:** simple
**Status:** done

## Changes

- `claude-docker/entrypoint.sh` (POSIX `sh`, dash in the image):
  - `seed_access_mcp NAME URL [DIR]`. With DIR, the presence check is `.projects[DIR].mcpServers[NAME]`, and the add runs in a subshell `( cd DIR && claude mcp add-json --scope local … )`, so the entrypoint's own cwd (`-w`, `--cwd`) is untouched.
  - New `retire_user_mcp NAME`: if `.mcpServers[NAME]` is present, run `claude mcp remove --scope user NAME`, with output silenced and only a warning on failure.
  - Call order: brain (user scope) → family-board for `/workspaces/dev` when that directory exists → retire family-board at user scope.
  - Rewrite the comment above that says entries are "added once and never removed".
- `claude-docker/README.md`: the `--brain` row, and the Cloudflare Access MCPs section, including the "warns for both" paragraph.
- `specs/CURRENT.md`: line 49 now says brain-only add-if-missing/warn rules are kept; a new 0018 line covers family-board local scope and retirement.
- `OPEN.md`: the family-board item rewritten to the cd-dev live check; new item: the 0014 branch rebases onto 0018 before landing, and the retire call stays until no pre-0018 image is launched.

## Steps

1. Edit `entrypoint.sh`; `sh -n` it.
2. Harness (scratch, `HOME` only, no `CLAUDE_CONFIG_DIR`): extract the MCP block with `sed`, replace `/workspaces/dev` with a scratch dir, run it under `sh`.
   - Initial state: a user-scope `family-board` and no brain.
   - After run 1, `claude mcp get`:
     - family-board is local scope from the dev dir and absent from a sibling;
     - brain is user scope;
     - the cwd after the block is unchanged.
   - Run 2: no output (idempotent).
   - Run 3, with a stub `claude` on `PATH` that exits 1: only warnings, and the block ends with exit 0.
3. README, CURRENT.md, OPEN.md.
4. Commit on the branch, fast-forward `main`, push (standing rule).
5. Live (owner, host): rebuild the image.
   - Relaunch `cd-tools`: `claude mcp get family-board` reports not found.
   - In `cd-dev`: `claude mcp get family-board` reports local scope and Connected.

## Acceptance Checklist

- [x] REQ-1: harness: local `family-board` visible from the dev dir only; cwd unchanged. — verified: `get` from dev dir: Local config; from sibling and start dir: not found; `cwd-after` = start dir.
- [x] REQ-2: harness: user-scope entry removed; second run silent. — verified: user entry gone after run 1; run 2 printed nothing, exit 0.
- [x] REQ-3: harness: `brain` still at user scope. — verified: `get brain`: User config.
- [x] REQ-4: harness with failing stub `claude`: warnings only, exit 0. — verified: three warnings, exit 0 under `sh -eu`.
- [x] Live: cd-tools without, cd-dev with and Connected (owner, after rebuild). — verified: cd-tools `claude mcp get family-board` not found (2026-12-02); cd-dev Local config, Connected, `${VAR}` placeholder headers only, 16 tools in `/mcp` (2026-12-08).
