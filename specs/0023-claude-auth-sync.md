# 0023 — `--claude-auth` survives a host re-login

**Status:** done

## Purpose

`--claude-auth` (every `cd-*` launcher passes it) bind-mounts the single file `<config-dir>/.credentials.json` from the Windows host into the box. A bind mount of a file pins that file's inode. Claude Code writes the file in place on a token refresh (`O_WRONLY|O_CREAT|O_NOFOLLOW`, no rename), so refreshes already flow both ways. But `/logout` unlinks the file and the next `/login` creates a new one, so every running box keeps the dead token and fails with `401 … run /login` until it is relaunched (confirmed on the host 2026-12-08).

The fix the open item proposed, mounting a directory and symlinking the box file into it, cannot work: Claude Code refuses to read credentials through a symlink (`refused-symlink`), and the only directory that holds the file in the box is the box's whole `~/.claude`. Mounting the host's whole config dir would also hand every box the host transcripts and history.

Instead, the boxes mount a staging copy on the WSL disk whose inode never changes, and `run.sh` keeps it in sync with the host file for as long as the box runs.

## Requirements

- REQ-1: With `--claude-auth`, `run.sh` SHALL bind-mount a staging file, `~/.cache/claude-docker/claude-auth/.credentials.json` on the WSL side (directory 0700, file 0600), over `/home/claude/.claude/.credentials.json`, and no longer the host file itself. Every box shares the one staging file.
- REQ-2: Before `docker run`, `run.sh` SHALL seed the staging file: copy the host file when the staging file is missing, and otherwise run one sync pass (REQ-3). It SHALL still fail loudly, as today, when the host file does not exist. If seeding fails for any other reason, `run.sh` SHALL warn and fall back to mounting the host file directly rather than block the launch.
- REQ-3: A sync pass SHALL compare both files with the content last synced. Only the host changed: copy host to staging. Only staging changed: copy staging to host. Both changed: the newer mtime wins. A source that is not valid JSON (mid-write) SHALL be skipped until the next pass. A missing host file (logged out) SHALL leave staging untouched and not be recreated.
- REQ-4: Every copy SHALL write the destination in place (truncate and write, same inode), never by rename, so the staging bind mount in running boxes stays live.
- REQ-5: While the box runs, `run.sh` SHALL run a sync pass every 5 seconds in the background, and stop it when `run.sh` exits. Passes from several boxes SHALL be serialized by a lock, so two loops never copy at once.
- REQ-6: The sync SHALL never print credential content, and a failing pass SHALL NOT stop the box or the loop; it SHALL log one line per distinct error to `sync.log` beside the staging file (the terminal belongs to Claude Code's UI). The loop SHALL also exit when `run.sh` dies without its EXIT trap.
- REQ-7: `--claude-auth` help, the README row and the comment above the mount SHALL describe the staging copy and the sync.

## Scenarios

### Scenario: Host re-login while boxes run
- **Given** two boxes launched with `--claude-auth`
- **When** the owner runs `/logout` then `/login` in the host session
- **Then** within one sync interval the staging file holds the new token, both boxes pick it up on Claude Code's next credential check, and neither needs a relaunch

### Scenario: Token refresh inside a box
- **Given** a box refreshes its OAuth token (written in place into the staging file)
- **When** the next sync pass runs
- **Then** the host file holds the refreshed token, so the host session does not use the rotated-out refresh token

### Scenario: Host logged out
- **Given** the host file has been deleted by `/logout`
- **When** a sync pass runs
- **Then** the staging file is left as it is, and the host file is not recreated

## Out of scope

- Exposure: a `--yolo` box can still read and write the real credential, exactly as today.
- Sessions whose `run.sh` has already exited (a detached box): no loop runs for them.
- Hosts without python3 (`run.sh` already needs it).
