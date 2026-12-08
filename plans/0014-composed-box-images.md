# Plan 0014 — Composed box images: slim base plus features per box

**Spec:** specs/0014-composed-box-images.md
**Effort:** big
**Status:** approved

## Approach

`run.sh` composes the image a box runs on. The `Dockerfile` shrinks to the base (`claude-code:local`, still built by hand on the host). Each other tool becomes a feature directory with up to three parts: a build stage that installs the tool into the same path it has today, a snippet for the final stage, and a list of required features.

**Composition.** `lib/features.sh` writes one Dockerfile to stdin of `docker build`: a shared `fetch` stage (the base's pinned Ubuntu digest plus `ca-certificates`, curl, unzip, xz, git, python3), the build stages of the resolved features, then the final stages. Each stage installs whatever else its block needs at build time (ICU for `dotnet`, a JDK for `android`, the system git `safe.directory` before `flutter precache`). The final image is a chain: `FROM <base> AS final-<first>`, then `FROM final-<prev> AS final-<next>`, one per feature in catalog order, so every final-stage step belongs to a named feature. The chain switches to `USER root` with `HOME=/nonexistent` and ends on `USER 1000:1000` and a check that nothing under `/home/claude` is owned by root (the base's last step explains why that matters). A snippet is `COPY --link --from=feat-<name>` of the tool's tree to its path today (`/opt/flutter`, `/usr/local/go`, `/usr/local/aws-cli`, the versioned Gradle directory and so on), with `--chown=1000:1000` only on the trees uid 1000 owns today (flutter, android, tfenv, tofuenv), plus its `ENV` lines and the few steps that must touch the system (apt packages, `/usr/local/bin` symlinks, system git config). Each block keeps its own architecture checks; a stage whose tool does not exist on the build architecture still creates the target path empty, so `COPY` never fails and the tool is absent as it is today. Build stages start from `fetch`, never from the base, so a base rebuild reuses them from the build cache with no download (REQ-11), and a feature set reuses the cached stages of every other set (REQ-12). Final-stage apt steps use BuildKit cache mounts for `/var/cache/apt` and `/var/lib/apt` with `docker-clean` removed, so a base rebuild reinstalls JDK, ICU and the Chrome libraries from cache; `azure-cli` stays unpinned as today. On-disk layers are shared only where two sets have the same features before them in catalog order; identical sets share one image.

**Build-time needs between features.** `android` needs a JDK to run `sdkmanager`, so its stage installs one from apt and its snippet installs the same package in the final image. `sql` copies the .NET tree from `feat-dotnet`, with `DOTNET_ROOT`, ICU and an existing `HOME`, to run `dotnet tool install`. `playwright` installs into the system Python, so it is a final-stage step with a `uv` cache mount outside `/home` (`UV_CACHE_DIR=/var/cache/uv`), and it keeps today's check against the Chrome major version. `CHROME_EXECUTABLE`, set in Flutter's `ENV` block today, moves to `chrome`, since `playwright` reads it too.

**Identity and reuse.** The base is pinned by id: `run.sh` tags the image it resolved as `claude-code-base:<12 hex of its id>` and the composed Dockerfile builds `FROM` that tag, so a base rebuilt during a launch cannot slip in under the old hash. The tag is `claude-code-box:<12 hex>`: sha256 (`sha256sum`, or `shasum -a 256` on a Mac) over the composed Dockerfile text and the contents of every file in the resolved features' directories. The Dockerfile text carries the base id, the resolved names and whatever `lib/features.sh` generates, so a change to the composer changes the tag too. A launch runs `docker image inspect` on the base and on the tag; a hit goes straight to `docker run` (REQ-6). `docker build -t` tags only on success, which gives the first half of REQ-10.

**Build on a miss.** One `docker build --progress=plain`: with a TTY the output also goes to the terminal, and it always goes to `~/.cache/claude-docker/build-<tag>.<pid>.log`. On failure the last `[feat-<name> …]` or `[final-<name> …]` stage in the log names the feature, and the launch prints it with the log's last lines. The build passes no `--secret`, no `--build-arg` from the environment and no workspace: its context is the `features/` directory only (REQ-8).

**Last good image and pruning.** `~/.config/claude-docker/images/<box_key>` (host side, outside every mount) holds the tag, the base image id, the features and each feature's recipe hash from that box's last image that built, and is touched on every launch. On a miss the launch compares against it and prints one line before building: which features' recipes changed, or that the base did (REQ-18). A failed build falls back to it, and `CLAUDE_DOCKER_FEATURES` then lists what that image holds. A one-off `--with` rewrites the file; the launcher's usual set is rebuilt from the build cache at its next launch. After a successful build the launch removes, with a plain `docker rmi` that refuses an image a container still uses, every `claude-code-box:*` and `claude-code-base:*` tag that no state file names and no `.pending/<tag>` marker holds, so a parallel launch's fresh image survives until its state file is written (markers older than a day are swept). State files untouched for 30 days are deleted first, so a retired launcher or a one-off directory does not keep its image forever (REQ-16). `box_key` falls back to the basename outside the dev root, so two such directories share a state file; the fallback line names the image's features, which makes that visible.

**Declaration.** Features come from `--with` on the command line (launchers pass theirs before `"$@"`, so a one-off `cd-rr --with go -- --continue` unites with it) and from the credential flags `--aws` (`aws`), `--ado` and `--ado-admin` (`azure`), `--tfe` and `--tofu` (`terraform`). No file in a workspace is read. `full` expands to the whole catalog. Names are checked right after flag parsing, before any 1Password read, token probe or stage registration (REQ-5); the build runs after the env file is loaded and before those. The no-name default is one variable in `run.sh`, shipped as `full` and set to empty in the last step.

**In the box.** `run.sh` passes `CLAUDE_DOCKER_FEATURES` (what this box holds) and `CLAUDE_DOCKER_FEATURE_CATALOG` (all names) as plain env, so neither can go stale in an image. A small `claude-docker-features` command in the base prints both. The relaunch rule itself belongs in the owner's global `CLAUDE.md`, next to the `+<path>` rule; this plan proposes the text and the host installs it.

**Trust.** Recipes live in `claude-docker/features/`, inside the launcher directory, so `run.sh`'s existing safeguard covers them: any workspace mount that contains the launcher directory gets it overlaid read-only, and `--tools` (cd-tools) lifts that. A workspace that is the launcher directory or lies inside it gets no overlay (`run.sh:561-562`), so such a box can edit recipes too, exactly as it can already edit `run.sh`; REQ-9's exception covers both. cd-dev and cd-stage cannot edit a recipe. An automatic build adds no new reach, but it does remove the manual `docker build` the owner runs today after a Dockerfile change. A recipe change now takes effect at the next launch of a box that names the feature. The owner chose that over a pinned copy with review, with the changed-features line for visibility; pinning only recipes would leave `run.sh` unpinned.

**Rollback.** Before step 2 the host tags today's image `claude-code:monolith`. `CLAUDE_DOCKER_COMPOSE=off` makes `run.sh` use the image as given and ignore `--with`; with `CLAUDE_DOCKER_IMAGE=claude-code:monolith` that is today's behavior exactly. Both are exported in the shell: `IMAGE` is read before the env file (`run.sh:33`). Both go away after the default flips and has run for a week.

**Order with open work.** 0009's live check (sbp.ct on SDK 10) and the Go toolchain cleanup in `OPEN.md` close first, or they are checked on the composed image instead; otherwise two changes are tested at once.

The box has no Docker, so unit tests use a stub `docker` as `lib/test_stage.py` does, and every live step runs on the host through the control session.

## Changes

- `claude-docker/lib/features.sh` (new, sourced by `run.sh` like `lib/stage.sh`; bash 3.2 safe) — parse and unite lists, resolve `requires`, reject unknown names with the catalog, map credential flags, compute the tag, write the composed Dockerfile, build per target, last-good state, prune, the `off` switch.
- `claude-docker/lib/test_features.py` (new) — unit tests with a stub `docker`.
- `claude-docker/features/_fetch.Dockerfile` (new) — the shared fetch stage. New pattern, no precedent: recipes split per feature so `run.sh` can compose only the named ones; `lib/features.sh` precedents `lib/stage.sh`, `lib/test_features.py` precedents `lib/test_stage.py`.
- `claude-docker/features/<name>/{stage.Dockerfile,final.Dockerfile,requires}` (new) for `aws`, `azure`, `terraform`, `android`, `chrome`, `flutter`, `playwright`, `dotnet`, `sql`, `go` — each block moved out of the `Dockerfile` with its pinned `ARG`s and hashes unchanged.
- `claude-docker/Dockerfile` — reduced to the base; adds `claude-docker-features`.
- `claude-docker/playwright-requirements.txt` — moves into `features/playwright/`.
- `claude-docker/run.sh` — `--with`, the default variable, the composition call before `docker run`, the two env vars, `--help` text.
- `claude-docker/launchers/cd-*` — each launcher's `--with` list (step 6).
- `claude-docker/README.md` — "Bundled CLIs" split into base and features, a "Features" section (`--with`, catalog, adding a recipe, fallback, rollback), "Extending the image", the threat model's runtime code-fetch list per feature, "Writable SDKs".
- `specs/CURRENT.md` — the "Bundled tools" lines rewritten at closeout.
- `OPEN.md` — the 0006 line shrinks to the escape-hatch note.

## Steps

1. Host preflight: Docker 23 or newer with BuildKit (`docker buildx version`), tag `claude-code:monolith`, and save a tool manifest from it: for every bundled CLI its `command -v` path, version and the owner of its install tree (`stat -c '%U %n'`), plus `env | sort`. That manifest is the baseline for step 3.
2. `lib/features.sh` and `lib/test_features.py`. Proof: tests pass in the box.
3. Recipes, the slim `Dockerfile` and the `run.sh` wiring, landed together so no launch meets a slim `claude-code:local` without `--with`. Until the host rebuilds the base, boxes compose `full` on top of the monolith: slower to build once, no tool missing. Proof on the host: base builds as `claude-code:local`; `--with full` builds; the manifest taken in the `full` image differs from the baseline only in the expected lines: `PATH` order, `CHROME_EXECUTABLE` now set by `chrome`, and any line the step names when it lands.
4. Live checks of the wiring: timed reuse launch against today's; first build of a new set; `--with fluter`; a scratch feature with a wrong hash (fallback line, then no last good); a launch with no TTY.
5. Base bump. Proof: change the Claude Code `ARG`, rebuild the base, launch; the log shows every `feat-*` step `CACHED`.
6. Launchers, one at a time, heaviest first: `cd-rr` (`flutter`, and `android` if its project builds for Android), then `cd-ct` and `cd-ws13` (`dotnet,sql,playwright`), `cd-inat` (`go`), then the rest from a marker-file scan run in a `cd-dev` box. Proof per launcher: the project's own build or test command passes in its box, and tools outside its list are absent.
7. Flip the default to base only (`FEATURES_DEFAULT` and the `run.sh --help` line that says a bare box gets `full`); propose the global `CLAUDE.md` rule text to the host. Proof: a bare `run.sh` launch has no feature tools; every launcher still passes its step 6 check.
8. README, `specs/CURRENT.md`, closeout. A week later: remove `claude-code:monolith` and `CLAUDE_DOCKER_COMPOSE=off`.

## Dependencies

- BuildKit on the host Docker (default since Docker 23) for `COPY --link` and cache mounts.

## Acceptance Checklist

- [x] REQ-1, REQ-14: the `full` image's tool manifest matches the monolith baseline, and the base image alone has none of the feature tools.
- [x] REQ-2: every moved recipe keeps its pinned version and hash check; a wrong hash fails its build (step 4's scratch feature).
- [x] REQ-3: `--with dotnet --with sql,go` starts a box with `dotnet`, `sqlcmd`, `sqlpackage` and `go` working and no `flutter`; `flutter doctor` and a web build pass in a `flutter` box.
- [x] REQ-4: `--aws`, `--ado`, `--ado-admin`, `--tfe` and `--tofu` each add their feature with no `--with` (unit test, and `aws --version` in a `cd-cis` box).
- [x] REQ-5: `--with fluter` exits non-zero before any `docker build`, names the value and prints the catalog (unit test and live).
- [x] REQ-6: a second launch shows no build and adds under one second, measured against today's launch. The offline launch was not run: the owner keeps the host online; a reuse calls only `docker image inspect`.
- [x] REQ-7: a first launch builds and starts with no prompt, once with a TTY and once without.
- [x] REQ-8: the stub-`docker` test shows the build's arguments carry no credential, secret, workspace or volume, and the context is `features/` only.
- [x] REQ-9: unit test that the feature set is a function of the arguments alone; after editing files in a box's workspace and home volume, its next launch has the same tag.
- [x] REQ-10: a wrong hash leaves no image under the new tag; the launch names the feature, prints the log's end and starts on the last good image; with the state file removed it exits non-zero.
- [x] REQ-11: after a base rebuild the launch log shows every `feat-*` step `CACHED` and no final-stage download other than apt (indexes and packages), `azure-cli`, and `playwright`'s wheels, which come from the `uv` cache mount.
- [x] REQ-12: two launchers with the same set report the same image id; building `flutter,android` after `flutter` shows the `feat-flutter` and `feat-chrome` stages `CACHED`.
- [x] REQ-13: `claude-docker-features` in a box prints the catalog and that box's features; the rule text is installed in the global `CLAUDE.md`. `claude-docker-features` listed each box's features in the REQ-15 proof (bus 20261208T120754Z-22e30c); the host installed the rule in its global `CLAUDE.md` (bus 20261208T122116Z-d3de53).
- [x] REQ-15: before step 7 a bare launch has every tool; after it, none of the feature tools; every launcher's step 6 check passes at the flip. Proven on `claude-code:slim` from d95aca0 (bus 20261208T120754Z-22e30c): `cd-ct` builds SBP.DataChecks and passes 2111 tests; `cd-ws13` builds BNPP.Reporting, but its 12 converter integration tests fail on a missing Arial font. That gap is not from 0014: the monolith ships the same single font package (`fonts-liberation`).
- [x] REQ-16: after a base rebuild and a relaunch of every box, `docker images claude-code-box` lists only tags named in the state files.
- [x] REQ-17: a child image passed as `CLAUDE_DOCKER_IMAGE` with `--with go` has both its own extras and `go`; `--ephemeral` reports the same image id as a normal launch.
- [x] REQ-18: after editing one recipe, the next launch of a box that names it prints that feature's name before the build, and a box that doesn't name it prints nothing and builds nothing.
- [x] Rigor gates run before step 2.
- [x] Tests pass.
