# Plan 0014 — Composed box images: slim base plus features per box

**Spec:** specs/0014-composed-box-images.md
**Effort:** big
**Status:** approved

## Approach

`run.sh` composes the image a box runs on. The `Dockerfile` shrinks to the base (`claude-code:local`, still built by hand on the host). Each other tool becomes a feature directory with up to three parts: a build stage that installs into its own `/opt/<tool>` tree, a snippet for the final stage, and a list of required features.

**Composition.** `lib/features.sh` writes one Dockerfile to stdin of `docker build`: a shared `fetch` stage (the base's pinned Ubuntu digest plus curl, unzip, xz, git), the build stages of the resolved features, then `FROM <base image>` followed by each feature's snippet in catalog order. A snippet is `COPY --link --chown=1000:1000 --from=feat-<name> /opt/<tool> /opt/<tool>`, its `ENV` lines and the few steps that must touch the system (apt packages, `/usr/local/bin` symlinks, system git config). Build stages start from `fetch`, never from the base, so a base rebuild leaves them cached, and `COPY --link` layers are re-attached without a copy. That covers REQ-11 and REQ-12. Final-stage apt steps use a BuildKit cache mount for the package archives, so a base rebuild reinstalls JDK, ICU, the Chrome libraries and `azure-cli` from cache.

**Build-time needs between features.** `android` needs a JDK to run `sdkmanager`, so its stage installs one from apt and its snippet installs the same package in the final image. `sql` copies `/opt/dotnet` from `feat-dotnet` to run `dotnet tool install`. `playwright` installs into the system Python, so it is a final-stage step with a `uv` cache mount, and it keeps today's check against the Chrome major version.

**Identity and reuse.** The tag is `claude-code-box:<12 hex>`: sha256 over the base image id, the sorted resolved feature names and the contents of their recipe files and the `fetch` stage. A launch runs `docker image inspect` on the base and on the tag; a hit goes straight to `docker run` (REQ-6). `docker build -t` tags only on success, which gives the first half of REQ-10.

**Build on a miss.** Each resolved feature's stage is built as its own `--target` first, so a failure names its feature; then the final image. Output goes to the terminal with a TTY and always to `~/.cache/claude-docker/build-<tag>.log`; a failure prints the feature and the log's last lines. The build passes no `--secret`, no `--build-arg` from the environment and no workspace: its context is the `features/` directory only (REQ-8).

**Last good image and pruning.** `~/.config/claude-docker/images/<box_key>` (host side, outside every mount) holds the tag, the base image id and each feature's recipe hash from that box's last image that built. On a miss the launch compares against it and prints one line before building: which features' recipes changed, or that the base did (REQ-18). A failed build falls back to it. After a successful build, every `claude-code-box:*` tag that no such file names is removed with a plain `docker rmi`, which refuses an image a container still uses (REQ-16).

**Declaration.** Features come from `--with` on the command line (launchers pass theirs before `"$@"`, so a one-off `cd-rr --with go -- --continue` unites with it) and from the credential flags `--aws` (`aws`), `--ado` and `--ado-admin` (`azure`), `--tfe` and `--tofu` (`terraform`). No file in a workspace is read. `full` expands to the whole catalog. The no-name default is one variable in `run.sh`, shipped as `full` and set to empty in the last step.

**In the box.** `run.sh` passes `CLAUDE_DOCKER_FEATURES` (what this box holds) and `CLAUDE_DOCKER_FEATURE_CATALOG` (all names) as plain env, so neither can go stale in an image. A small `claude-docker-features` command in the base prints both. The relaunch rule itself belongs in the owner's global `CLAUDE.md`, next to the `+<path>` rule; this plan proposes the text and the host installs it.

**Trust.** Recipes live in `claude-docker/features/`, inside the launcher directory, so `run.sh`'s existing safeguard covers them: any workspace mount that contains the launcher directory gets it overlaid read-only, and only `--tools` (cd-tools) lifts that. So cd-dev and cd-stage cannot edit a recipe, and cd-tools can, as it can already edit `run.sh`, which the host runs. An automatic build adds no new reach, but it does remove the manual `docker build` the owner runs today after a Dockerfile change. A recipe change now takes effect at the next launch of a box that names the feature. The owner chose that over a pinned copy with review, with the changed-features line for visibility; pinning only recipes would leave `run.sh` unpinned.

**Rollback.** Before step 2 the host tags today's image `claude-code:monolith`. `CLAUDE_DOCKER_FEATURES=off` makes `run.sh` use the image as given and ignore `--with`; with `CLAUDE_DOCKER_IMAGE=claude-code:monolith` that is today's behavior exactly. Both go away after the default flips and has run for a week.

**Order with open work.** 0009's live check (sbp.ct on SDK 10) and the Go toolchain cleanup in `OPEN.md` close first, or they are checked on the composed image instead; otherwise two changes are tested at once.

The box has no Docker, so unit tests use a stub `docker` as `lib/test_stage.py` does, and every live step runs on the host through the control session.

## Changes

- `claude-docker/lib/features.sh` (new, sourced by `run.sh` like `lib/stage.sh`; bash 3.2 safe) — parse and unite lists, resolve `requires`, reject unknown names with the catalog, map credential flags, compute the tag, write the composed Dockerfile, build per target, last-good state, prune, the `off` switch.
- `claude-docker/lib/test_features.py` (new) — unit tests with a stub `docker`.
- `claude-docker/features/_fetch.Dockerfile` (new) — the shared fetch stage.
- `claude-docker/features/<name>/{stage.Dockerfile,final.Dockerfile,requires}` (new) for `aws`, `azure`, `terraform`, `android`, `chrome`, `flutter`, `playwright`, `dotnet`, `sql`, `go` — each block moved out of the `Dockerfile` with its pinned `ARG`s and hashes unchanged.
- `claude-docker/Dockerfile` — reduced to the base; adds `claude-docker-features`.
- `claude-docker/playwright-requirements.txt` — moves into `features/playwright/`.
- `claude-docker/run.sh` — `--with`, the default variable, the composition call before `docker run`, the two env vars, `--help` text.
- `claude-docker/launchers/cd-*` — each launcher's `--with` list (step 6).
- `claude-docker/README.md` — "Bundled CLIs" split into base and features, a "Features" section (`--with`, catalog, adding a recipe, fallback, rollback), "Extending the image", the threat model's runtime code-fetch list per feature, "Writable SDKs".
- `specs/CURRENT.md` — the "Bundled tools" lines rewritten at closeout.
- `OPEN.md` — the 0006 line shrinks to the escape-hatch note.

## Steps

1. Host preflight: Docker 23 or newer with BuildKit (`docker buildx version`), tag `claude-code:monolith`, and save a tool manifest from it: for every bundled CLI its `command -v` path and version, plus `env | sort`. That manifest is the baseline for step 3.
2. `lib/features.sh` and `lib/test_features.py`. Proof: tests pass in the box.
3. Recipes and the slim `Dockerfile`. Proof on the host: base builds; `--with full` builds; the same manifest taken in the `full` image differs from the baseline in nothing but expected lines.
4. `run.sh` wiring. Proof, live: timed reuse launch against today's; first build of a new set; `--with fluter`; a scratch feature with a wrong hash (fallback line, then no last good); a launch with no TTY.
5. Base bump. Proof: change the Claude Code `ARG`, rebuild the base, launch; the log shows every `feat-*` step `CACHED`.
6. Launchers, one at a time, heaviest first: `cd-rr` (`flutter`, and `android` if its project builds for Android), then `cd-ct` and `cd-ws13` (`dotnet,sql,playwright`), `cd-inat` (`go`), then the rest from a marker-file scan run in a `cd-dev` box. Proof per launcher: the project's own build or test command passes in its box, and tools outside its list are absent.
7. Flip the default to base only; propose the global `CLAUDE.md` rule text to the host. Proof: a bare `run.sh` launch has no feature tools; every launcher still passes its step 6 check.
8. README, `specs/CURRENT.md`, closeout. A week later: remove `claude-code:monolith` and the `off` switch.

## Dependencies

- BuildKit on the host Docker (default since Docker 23) for `COPY --link` and cache mounts.

## Acceptance Checklist

- [ ] REQ-1, REQ-14: the `full` image's tool manifest matches the monolith baseline, and the base image alone has none of the feature tools.
- [ ] REQ-2: every moved recipe keeps its pinned version and hash check; a wrong hash fails its build (step 4's scratch feature).
- [ ] REQ-3: `--with dotnet --with sql,go` starts a box with `dotnet`, `sqlcmd`, `sqlpackage` and `go` working and no `flutter`; `flutter doctor` and a web build pass in a `flutter` box.
- [ ] REQ-4: `--aws`, `--ado`, `--ado-admin`, `--tfe` and `--tofu` each add their feature with no `--with` (unit test, and `aws --version` in a `cd-cis` box).
- [ ] REQ-5: `--with fluter` exits non-zero before any `docker build`, names the value and prints the catalog (unit test and live).
- [ ] REQ-6: a second launch shows no build and adds under one second, measured against today's launch; it also succeeds with the host offline.
- [ ] REQ-7: a first launch builds and starts with no prompt, once with a TTY and once without.
- [ ] REQ-8: the stub-`docker` test shows the build's arguments carry no credential, secret, workspace or volume, and the context is `features/` only.
- [ ] REQ-9: unit test that the feature set is a function of the arguments alone; after editing files in a box's workspace and home volume, its next launch has the same tag.
- [ ] REQ-10: a wrong hash leaves no image under the new tag; the launch names the feature, prints the log's end and starts on the last good image; with the state file removed it exits non-zero.
- [ ] REQ-11: after a base rebuild the launch log shows every `feat-*` step `CACHED`.
- [ ] REQ-12: two launchers with the same set report the same image id; a `flutter` box and a `flutter,android` box list the same layer digest for `/opt/flutter`.
- [ ] REQ-13: `claude-docker-features` in a box prints the catalog and that box's features; the rule text is installed in the global `CLAUDE.md`.
- [ ] REQ-15: before step 7 a bare launch has every tool; after it, none of the feature tools; every launcher's step 6 check passes at the flip.
- [ ] REQ-16: after a base rebuild and a relaunch of every box, `docker images claude-code-box` lists only tags named in the state files.
- [ ] REQ-17: a child image passed as `CLAUDE_DOCKER_IMAGE` with `--with go` has both its own extras and `go`; `--ephemeral` reports the same image id as a normal launch.
- [ ] REQ-18: after editing one recipe, the next launch of a box that names it prints that feature's name before the build, and a box that doesn't name it prints nothing and builds nothing.
- [ ] Rigor gates run before step 2.
- [ ] Tests pass.
