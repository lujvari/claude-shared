# 0014 — Composed box images: slim base plus features per box

**Status:** approved

## Purpose

Every box carries every tool any one box ever asked for: Flutter, the Android SDK, three .NET SDKs, Go, the SQL Server tools, the AWS and Azure CLIs. The image is large, each tool widens every box's runtime code-fetch surface, and a Claude Code bump rebuilds all of them. A box should start on a slim base plus only the tools it names, without a slow start when nothing changed. Changes what the image ships, set by 0001, 0003 and 0009; replaces 0006's route (a repo setup script) for any tool worth curating.

## Requirements

- REQ-1: The base image SHALL hold only what every box needs: Claude Code, git, `gh`, `glab`, Node with `pnpm`, Python with `uv`, tmux, and what the entrypoint and hooks run on. Every other tool the image ships today SHALL be a named feature in a catalog kept in this repository.
- REQ-2: Each feature SHALL install pinned versions checked against hashes kept in version control, under the same pin policy as today, and MAY name other features it requires.
- REQ-3: `run.sh --with <feature>[,<feature>…]`, repeatable with the lists united, SHALL start the box on an image holding the base, the named features and the features they require. Each feature's tools SHALL be on the default PATH with their environment set and SHALL work as they do in today's image.
- REQ-4: A credential flag whose CLI is a feature (`--aws`, `--ado`, `--ado-admin`, `--tfe`, `--tofu`) SHALL add that feature without it being named.
- REQ-5: An unknown feature name SHALL stop the launch before anything is built or started, naming the bad value and listing the catalog.
- REQ-6: When an image already exists for the same base, the same feature set and the same feature recipes, the launch SHALL use it with no build and no network access.
- REQ-7: When no such image exists, the launch SHALL build it and then start the box, with or without a TTY and with no prompt.
- REQ-8: A build SHALL receive no credential, no workspace and no home volume, and SHALL run nothing that comes from a workspace.
- REQ-9: Nothing inside a box or its workspaces SHALL change which features its next launch gets or what a feature installs. The one exception is a box that can already change the launcher itself: one launched with `--tools`, or one whose workspace is the launcher directory or inside it.
- REQ-10: A failed build SHALL leave no image a later launch would take for the finished one. The launch SHALL print the failing feature and the end of its log, then start the box on that box's last good image with one line naming what is missing or stale; with no last good image it SHALL stop non-zero.
- REQ-11: A base rebuild SHALL NOT download again a feature whose recipe did not change.
- REQ-12: Boxes with the same feature set SHALL share one image, and building a set SHALL NOT download again a feature another set has already built from the same recipe.
- REQ-13: A box SHALL be able to print the catalog and which features it holds. Its instructions SHALL tell a session that lacks a tool to ask the owner for a relaunch with `--with <feature>`, or, for a tool not in the catalog, to queue a request to the tooling box.
- REQ-14: `--with full` SHALL select every feature, giving the tool set of today's image.
- REQ-15: A launch that names no feature SHALL get `full` until every shipped launcher names its own features and each has been checked in its box; from then on it SHALL get the base only.
- REQ-16: Composed images that no box's current feature set refers to and no container uses SHALL be removed when a newer one is built, so rebuilds do not grow disk use without bound.
- REQ-17: `CLAUDE_DOCKER_IMAGE` SHALL keep working, with features composed on top of the image it names, and `--ephemeral` SHALL get the same composed image as a normal launch.
- REQ-18: A launch that builds because a feature's recipe changed since that box's last build SHALL print one line naming the changed features before it builds. Recipe changes SHALL need no other step to take effect.

## Scenarios

### Scenario: Reused box
- **Given** a box whose launcher names `flutter` and whose composed image exists
- **When** the owner launches it again with nothing changed
- **Then** no build runs and the box starts as fast as it does today

### Scenario: First launch of a new feature set
- **Given** a launcher that names `dotnet,sql` and no image for that set
- **When** the owner launches it
- **Then** the image is built without a prompt and the box starts with `dotnet`, `sqlcmd` and `sqlpackage` on PATH and no `flutter`

### Scenario: One-off extra tool
- **Given** a running box without Go whose session needs `go`
- **When** the session asks for a relaunch and the owner runs the launcher with `--with go -- --continue`
- **Then** the resumed box has `go` on PATH and the launcher file is unchanged

### Scenario: Claude Code bump
- **Given** composed images for several feature sets
- **When** the base is rebuilt with a new Claude Code version and a box is launched
- **Then** its image is rebuilt without downloading Flutter, Android or .NET again

### Scenario: Broken recipe
- **Given** a feature whose pinned download no longer matches its hash
- **When** a box that names it is launched
- **Then** the launch prints the failing feature, starts the box on its last good image and says which image it is running

### Scenario: Fleet relaunch after a change
- **Given** a rebuilt base and a relaunch of every box with no TTY
- **When** the boxes start
- **Then** each is built as needed with no prompt and none is skipped, and composed images no box refers to any more are removed

### Scenario: Box tries to add a tool by itself
- **Given** a session that edits any file in its workspace or home volume
- **When** the box is next launched by its launcher
- **Then** its feature set is the launcher's, unchanged

### Scenario: Unknown feature
- **Given** a launch with `--with fluter`
- **When** `run.sh` parses it
- **Then** it stops before building, names `fluter` and lists the catalog

### Scenario: Credential flag brings its CLI
- **Given** a launch with `--aws` and no `--with`
- **When** the box starts
- **Then** `aws --version` works in it

### Scenario: Build sees nothing of the box
- **Given** a launch with credential flags, workspaces and a home volume that builds an image
- **When** the build runs
- **Then** it receives none of them, and its only input is the feature catalog

### Scenario: Two boxes, same set
- **Given** two launchers that name `dotnet,sql`, and a third that names `dotnet` and launches after them
- **When** all three start
- **Then** the first two run on one image and the third downloads no .NET SDK

### Scenario: Session asks what it has
- **Given** a box launched with `--with go`
- **When** the session runs `claude-docker-features`
- **Then** it prints the catalog and `go` as the box's feature

### Scenario: No feature named
- **Given** a launch that names no feature
- **When** the box starts before the default flips
- **Then** it has every tool today's image has, as with `--with full`; after the flip it has none of the feature tools

### Scenario: Child image
- **Given** `CLAUDE_DOCKER_IMAGE` naming an image built `FROM claude-code:local` with its own extras
- **When** a box is launched with `--with go`, and again with `--ephemeral`
- **Then** both launches run one image holding the extras and `go`

### Scenario: Recipe edited
- **Given** an edit to the `go` recipe since a box's last build
- **When** that box, which names `go`, is launched, and then a box that does not
- **Then** the first prints `go` as changed before building; the second prints nothing and builds nothing

## Constraints

- A reused launch adds under one second to today's start.
- Supported architectures stay as today, including the tools that exist for x86_64 only.
- No migration step leaves a launcher without a tool it has today.

## Out of scope

- A review gate on recipe changes. Pinning the launcher, its hooks and the recipes together is a separate change.
- 0006's repo setup script. It stays parked for a tool only one project will ever need.
- Changing any tool's version, or adding tools the image does not ship today.
- Letting a project repository declare features.

## Open Questions

- The feature split. Default: `aws`, `azure`, `terraform` (tfenv and tofuenv), `android` (JDK, Gradle, Android SDK), `chrome` (Chrome for Testing, chromedriver and its libraries), `flutter` (requires `chrome`), `playwright` (requires `chrome`), `dotnet` (SDKs 8, 9, 10), `sql` (`sqlcmd`, `sqlpackage`; requires `dotnet`), `go`. OpenSpec stays in the base.
- Each launcher's feature list. Default: derived from marker files in each project (`pubspec.yaml`, `*.csproj`, `go.mod`, `*.tf` and the like), then checked by a smoke run in that box before the default of REQ-15 flips.
- Where a feature list is declared. Default: host side only (launcher or command line), like `+<path>` mounts today; a repository file would let a session widen its own box.
