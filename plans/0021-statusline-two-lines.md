# Plan 0021 — Box statusline tags on a second line

**Spec:** specs/0021-statusline-two-lines.md
**Effort:** simple
**Status:** done

## Approach

Change only the wrapper that `run.sh` writes from its `WRAP` heredoc at launch. Build the tag string without trailing spaces (one space between `docker:` and `token-dead:` when both are set), then print: the host body alone when there is no tag; the tag alone when the body is empty; otherwise `body\ntag`. `$(...)` already strips the host script's trailing newlines, so line 1 never doubles up, and nothing ends in a newline (the docs don't say whether a trailing newline adds an empty row). Claude Code renders each stdout line as a separate statusline row, ANSI colours included (code.claude.com/docs/en/statusline, "Multiple lines"). The host's `statusline-command.sh` stays as it is (REQ-5). Boxes pick up the change on their next launch, because the wrapper is generated per launch.

## Changes

- `claude-docker/run.sh` — the `WRAP` heredoc and the comment above it.
- `claude-docker/lib/test_statusline.py` — new: extracts the heredoc from `run.sh`, points it at a stub host script, and checks both tags, each tag alone, no tags, empty variables, empty host output, and no trailing space or newline.
- `claude-docker/README.md` — "Statusline tag for active opt-ins" and the token-probe paragraph say "second line" instead of "prepended".
- `specs/CURRENT.md` (closeout) — the statusline wrapper line (0001) says the tags go on a second line, citing 0021.

## Acceptance Checklist

- [x] REQ-1, REQ-2: both tags go on line 2, `docker:` first, colours kept, no trailing space or newline. — verified: `lib/test_statusline.py` `test_both_tags_go_on_line_two`, `test_docker_tag_alone`, `test_token_dead_alone`, `test_no_trailing_space_or_newline`; and the new wrapper run on this box's real host statusline printed `tools.claude-shared | Opus 5.5 | claude-shared | ctx ? | ✉ 2` then a yellow `docker:gh,brain,auth`.
- [x] REQ-3: no tag gives the host output alone, one line. — verified: `test_no_tags_is_passthrough`, `test_empty_tag_variables_count_as_unset`; the real host statusline with both variables unset printed one identical line.
- [x] REQ-4: empty host output gives the tag line only. — verified: `test_empty_host_output_prints_only_tags`.
- [x] REQ-5: the host statusline script is untouched. — verified: the diff changes only the generated wrapper in `run.sh`; the host file is still mounted read-only as `statusline-command.original.sh`.
- [x] REQ-1: in a relaunched box with opt-ins, Claude Code shows two statusline rows, the tags on the second, coloured, with no blank row. — verified: relaunched `cd-tools` (2026-12-02, `CLAUDE_DOCKER_FLAGS=gh,brain,auth`); the live `statusline-command.sh` printed the host line, then `\033[33mdocker:gh,brain,auth\033[0m` alone on line 2, no trailing newline.
- [x] Tests pass: `python3 -m unittest discover -s claude-docker/lib` and `-s claude-docker/hooks`. — verified: 2026-12-02 in the relaunched box, lib 108 tests OK (1 skipped), hooks 26 tests OK.
