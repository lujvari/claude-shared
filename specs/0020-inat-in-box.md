# 0020 — inat CLI in the box

**Status:** approved

## Purpose

Boxes have no `inat`, so a project's installed kits drift behind their sources until a host session notices (brain/entry-42 ran 5 days on a withdrawn rule; family-board, ringrecipe, myEntryPoint and claude-shared showed updates waiting on 2026-12-02). The owner wants a box to run `inat status` and `inat update` in its own project. Requested by the host control session, 2026-12-02. The image already leaves `~/.inat` writable beside the read-only host rules mount (0001).

## Requirements

- REQ-1: Every x86_64 box SHALL have `inat` on its PATH, at the same pinned version the host runs (0.9.0 today), and `inat --version` SHALL report that version.
- REQ-2: The image build SHALL check the `inat` download against the checksum its release publishes, and SHALL fail on a mismatch.
- REQ-3: `inat`'s cache and global config in a box SHALL survive a relaunch of the box when the home volume is mounted, and SHALL NOT be baked into the image.
- REQ-4: `inat`'s fetches SHALL authenticate only through the git credentials the box already has from its launch flags (`--gh`, `--glab`, `--ado`); launching a box SHALL NOT forward any new credential for `inat`.
- REQ-5: A fetch from a source whose host the box holds no credential for SHALL fail without waiting for input, with an error that names the source or its host.
- REQ-6: In-box `inat` SHALL NOT change the host's user-scope inat rules, which stay mounted read-only.
- REQ-7: On an architecture with no published Linux build of `inat` (arm64 today), the image SHALL still build, without `inat`.

## Scenarios

### Scenario: Update a project's kits from a box
- **Given** a box launched with `--gh` on a project whose `.inat/config.json` lists the source `https://github.com/lujvari/kits`, with an update waiting upstream
- **When** the session runs `inat status`, then `inat update`
- **Then** `status` reports the update available, `update` delivers the changed files into the project's own tree, and a second `status` reports no update

### Scenario: Source on a host the box has no token for
- **Given** a box launched without `--glab` on a project with a source on `sbp.gitlab.schubergphilis.com`
- **When** the session runs `inat update`
- **Then** it exits non-zero within seconds with an error naming that source or host, and no terminal prompt appears

### Scenario: Cache survives a relaunch
- **Given** a box ran `inat update` once, filling `~/.inat/cache`
- **When** the box is stopped and launched again with the home volume
- **Then** the cache is still there, and `inat refresh` works without a network fetch

### Scenario: Version matches the host
- **Given** the host runs inat 0.9.0
- **When** a freshly built box runs `inat --version`
- **Then** it prints 0.9.0

## Constraints

- No new network access at box start; `inat` reaches the network only when a session runs it.
- Bumping the pinned version is one change in one place, with the new checksum.

## Open Questions

- A session-start notice when `inat status` reports an update (host's step 4) is a separate behaviour change. Default: its own spec after this one ships, so this one stays one change.
- Global agents in the box's own `~/.inat/config.json`. Default: none are added; a box manages its project's agents only, and user-scope rules keep coming from the host.
