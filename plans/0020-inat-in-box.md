# Plan 0020 — inat CLI in the box

**Spec:** specs/0020-inat-in-box.md
**Effort:** simple
**Status:** done

## Approach

Install the published static Linux build from the public GitHub release `schubergphilis/inat` `v${INAT_VERSION}` (`inat-<ver>-x86_64-unknown-linux-gnu.tar.gz`), the same pattern as the `uv` block: version and sha256 pinned as `ARG`s (hash taken from the release's `SHA256SUMS` once, not fetched at build), `sha256sum -c`, `install -m 0755` to `/usr/local/bin/inat`. Only x86_64 has a Linux build; other arches print a skip line and continue (REQ-7).

Nothing else changes, because the rest already holds (checked in a box on 2026-12-02 with the release binary and a scratch `HOME`):

- inat shells out to `git` (with `git` off PATH every source reports "unreachable"), so the system-level credential helpers that `--gh`/`--glab`/`--ado` set up apply as they are (REQ-4). No new forwarded variable.
- Without a GitLab token, `inat sources add https://sbp.gitlab.schubergphilis.com/...` exits 1 in 0.2 s with `git operation failed: authentication required` and the host in the URL (REQ-5). A session's Bash has no TTY, so git cannot prompt. `GIT_TERMINAL_PROMPT` is left alone: setting it image-wide would change every git call for a case that doesn't occur.
- `~/.inat` is created empty in the image (0001) and lives on the `claude-code-root` home volume; only `~/.inat/rules` is the host's read-only mount (REQ-3, REQ-6).

The 0014 composed-images worktree has its own base Dockerfile; the block goes there when `0014-composed` is rebased onto main (already required for 0018), not now.

## Changes

- `claude-docker/Dockerfile` — `ARG INAT_VERSION=0.9.0`, `ARG INAT_SHA256_X86_64=8c739542821f468ebe87a3ae4160de31d0fb70f24211bcf1f355b4274802f298` beside the other pins; a `RUN` block after `uv` that installs it on x86_64 and skips elsewhere.
- `claude-docker/README.md` — add `inat` to "Bundled CLIs", with one line: x86_64 only, fetches ride the `--gh`/`--glab`/`--ado` git credentials, cache and global config on the home volume.
- `OPEN.md` — when the 0014 item is next touched: port the inat block on rebase.
- `specs/CURRENT.md` (closeout) — one line under "Bundled tools and package managers".

## Acceptance Checklist

- [x] REQ-2: `docker build` of the image passes with the pinned hash; with one hex digit of `INAT_SHA256_X86_64` changed via `--build-arg`, the build fails at the inat step.
  Host-only (the box has no Docker): asked of the host on the bus with the rebuild. — verified by host 2026-12-03 (bus 20261203T093039Z-72fb0c): build log `/tmp/inat.tar.gz: OK`; zero-hash build failed with "computed checksum did NOT match", nothing tagged.
- [x] REQ-1: in a box from the rebuilt image, `inat --version` prints `inat version 0.9.0` and `command -v inat` is `/usr/local/bin/inat`. — verified in relaunched cd-tools 2026-12-03: both as stated.
- [x] REQ-7: the inat block on a non-x86_64 arch takes the skip branch, prints a skip line and exits 0. — verified: a copy of the block (cleanup omitted) with `ARCH=aarch64` printed `inat: no Linux build for aarch64, skipped`, exit 0; the same copy with the pinned hash installed 0.9.0, and with a changed hash failed at `sha256sum -c` with nothing installed.
- [x] REQ-4: in a relaunched `cd-tools` box (`--gh`), `inat status` in `/workspaces/claude-shared` reports each kit (no "source unreachable"); `env | grep -ci inat` shows no inat credential variable. — verified 2026-12-03: kits/dev-workflow and kits/meta report "update available", none unreachable; grep count 0.
- [ ] REQ-5: in the same box (no `--glab`), in a scratch project, `inat sources add https://sbp.gitlab.schubergphilis.com/sbp-ai/kits.git` exits non-zero within 5 s naming the host, with no prompt. — partial 2026-12-03: exits 1 in 0 s with no prompt, but the error is `git operation failed: authentication required: Repository not found.`, which names neither source nor host. That text comes from inat itself; tracked in OPEN.md.
- [x] REQ-3: after that `inat status`, `ls ~/.inat/cache` is non-empty; relaunch the box; it is still non-empty. `docker run --rm --entrypoint ls claude-code:local -A /home/claude/.inat` (host) lists only `rules` or nothing. — verified 2026-12-03: cache non-empty; its `sbp` entry dates from 2026-05-20, older than this container (started 09:35Z), so the volume persists across relaunch; host check printed only `rules`.
- [x] REQ-6: in the box, `touch ~/.inat/rules/x` fails with "Read-only file system". — verified 2026-12-03.
- [x] Tests pass: `python3 -m unittest discover -s claude-docker/lib` and `-s claude-docker/hooks`. — verified: both OK (lib: 1 skipped), 2026-12-02.
