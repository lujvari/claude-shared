# claude-docker

Hardened Docker container for running Claude Code. Filesystem access is scoped to the directories you pass in; your host statusline, skills, agents, and commands come along via read-only bind-mounts.

Base CLIs on the default PATH, in every box: `claude`, `gh`, `glab`, `openspec`, `uv`, `uvx`, `pnpm`, `pnpx`, Node 20 (`node`, `npm`, `npx`), the system `python3`, `git-lfs` (filters installed system-wide, so LFS repos work in a fresh container) `inat` (x86_64 only, pinned to the host's version; `inat status` / `inat update` in a project fetch through the same git credentials as `--gh` / `--glab` / `--ado`, so a source on a host the box has no token for fails at once, and its cache and global config live on the home volume beside the read-only host rules) and `claude-docker-features`. Everything else (`aws`, `az`, `tfenv`/`tofuenv`, `flutter`/`dart`, Chrome for Testing and `chromedriver`, Playwright, the Android SDK and Gradle, `dotnet`, `sqlcmd`, `sqlpackage`, `go`) is a [feature](#features): a box gets it only when it names it with `--with`, or through the credential flag that needs it. See [Credential opt-in](#credential-opt-in) for `gh` / `glab` / `aws` / `tfe` / `tofu` / `ado`; `openspec`, the package managers (`uv`/`uvx`/`pnpm`/`pnpx`), and the version managers (`tfenv`/`tofuenv`) themselves need no flags.

## Install

```bash
# Build the base image from your checkout (one-time; rerun after Dockerfile
# changes). Feature images build themselves at launch; see Features.
docker build -t claude-code:local ./claude-docker

# Put on your PATH (create ~/bin if it doesn't exist)
mkdir -p ~/bin
ln -s "$(pwd)/claude-docker/run.sh" ~/bin/claude-docker
```

## Usage

```bash
claude-docker                             # current dir as workspace
claude-docker ~/repo-a ~/repo-b           # multi-workspace
claude-docker --yolo ~/repo               # alias for --dangerously-skip-permissions
claude-docker ~/repo -- --resume          # any claude flag after --
```

`claude-docker --help` (or `-h`) prints every wrapper flag with a one-line explanation — the canonical reference.

### Credential opt-in

**Credentials are off by default.** No AWS / GitHub / GitLab config, tokens, or env vars reach the container unless you explicitly opt in:

| Flag         | Effect |
|--------------|--------|
| `--aws`      | Mount `~/.aws/config` + `~/.aws/sso` (:ro) so SSO profiles work. **No ambient `AWS_*` is forwarded** — an ambient static key outranks `AWS_PROFILE` in the credential chain and a forwarded `AWS_REGION` overrides every profile's region, so both would silently shadow explicit per-tenant `--profile`/`--region` selection (the "ASR command silently hit Aegon" bug). Static IAM keys instead become a **named profile**: `run.sh` collects them from host env (`AWS_ACCESS_KEY_ID`/`AWS_SECRET_ACCESS_KEY`/`AWS_SESSION_TOKEN`) or, when those are unset, from a 1P item via `CLAUDE_DOCKER_AWS_OP_REF` (e.g. `op://claude-docker/aegon-aws`; fields `access_key_id`, `secret_access_key` required, `session_token`/`region` optional), and `entrypoint.sh` writes them into `~/.aws/credentials` under the profile named by `CLAUDE_DOCKER_AWS_STATIC_PROFILE` (default `aegon`). Select a tenant explicitly with `--profile`; there is no silent default identity. |
| `--gh`       | Forward `GH_TOKEN`/`GITHUB_TOKEN` **and** unmask in-container `gh auth login` state persisted in `claude-code-root`. Without this flag, `/home/claude/.config/gh/` is hidden by a tmpfs overlay so a prior login can't leak into a non-opted-in session. 1Password fallback: when neither `GH_TOKEN` nor `GITHUB_TOKEN` is set on the host and `CLAUDE_DOCKER_GITHUB_OP_REF` is an `op://` reference (e.g. `op://claude-docker/github-pat/credential`), `run.sh` runs `op read` to derive the token — same shape as `--ado`/`--jira`. Setting the ref makes 1Password **authoritative**: the `gh auth token` CLI fallback is skipped, so a stray host `gh` login can't shadow it (single source of truth). With `CLAUDE_DOCKER_GITHUB_PROFILE` set, a named profile instead: its own token, `github.com` only, `gh` login masked (see "Named GitHub profiles"). |
| `--glab`     | Forward `GITLAB_TOKEN`, sourced from the host env var or — when unset — from 1Password via `CLAUDE_DOCKER_GITLAB_OP_REF` (e.g. `op://claude-docker/gitlab-pat/credential`, `op read` on host). **No `glab-cli` config is mounted and no on-disk login is read** — GitLab auth is token-only. `/home/claude/.config/glab-cli/` is always tmpfs-masked so a stray in-container `glab auth login` can't persist and shadow the token. This deliberately forces the 1Password (or explicit env) path rather than silently reusing a stale on-disk glab login; without an op-ref or `GITLAB_TOKEN`, `--glab` has no GitLab auth. |
| `--tfe`      | Mount `~/.terraform.d/credentials.tfrc.json` (:ro) when present and forward `TF_TOKEN_app_terraform_io`. Targets `app.terraform.io` (HCP Terraform) only — self-hosted Terraform Enterprise hostnames and other `TF_TOKEN_<host>` variables are out of scope. Without the flag *and* without `--tofu`, `/home/claude/.terraform.d/` is hidden by a tmpfs overlay so a prior in-container `terraform login` can't leak. See [Terraform Cloud workflow](#terraform-cloud-workflow). |
| `--tofu`     | Mount `~/.tofurc` (:ro) when present — OpenTofu's CLI config file. Also mounts the shared `~/.terraform.d/credentials.tfrc.json` (:ro) and forwards `TF_TOKEN_app_terraform_io`, exactly like `--tfe`, because `tofu login app.terraform.io` writes the same file `terraform login` does. The same `/home/claude/.terraform.d/` tmpfs guard applies — masked only when *both* `--tfe` and `--tofu` are off. `/home/claude/.tofurc` is **not** masked when the flag is off (it's CLI config, not credentials — see [Threat model](#threat-model)). Composes freely with `--tfe`. See [Terraform Cloud workflow](#terraform-cloud-workflow). |
| `--ado`      | Forward `AZURE_DEVOPS_EXT_PAT` (the env var honoured by `az devops`) and configure a system-level git **credential helper** for `dev.azure.com` (token read from the env var at auth time, not embedded in URLs) so in-container `git clone` against private Azure Repos works without prompting. No on-disk config to mount — Azure DevOps PATs live in env vars or the host git credential helper, neither of which is forwarded automatically. 1Password fallback: when `AZURE_DEVOPS_EXT_PAT` is unset and `CLAUDE_DOCKER_ADO_OP_REF` is set to an `op://` reference (e.g. `op://claude-docker/AzureDevOps PAT/credential`), `run.sh` runs `op read` to derive the PAT — same shape as the `gh auth token` fallback `--gh` uses. Default host is `dev.azure.com`; set `CLAUDE_DOCKER_ADO_HOSTS` to a comma-separated list (e.g. to add legacy `*.visualstudio.com` hosts) to override. See [Private git module fetch](#private-git-module-fetch). With `CLAUDE_DOCKER_ADO_PROFILE` set, a named profile instead: its own PAT, offered to its own orgs only, tag `ado:<name>` (see "Named ADO profiles"). |
| `--ado-admin` | Forward a separate, elevated Azure DevOps PAT as `AZURE_DEVOPS_ADMIN_PAT` for admin changes (service accounts, service connections). Alongside `--ado`, never instead of it: git and `az devops` keep the everyday `AZURE_DEVOPS_EXT_PAT`, so admin rights apply only where a call uses this variable explicitly. Not baked into `cd-ct`; add it per session: `cd-ct --yolo --ado-admin`. |
| `--jira`     | Forward `JIRA_USER_EMAIL`, `JIRA_BASE_URL`, and `JIRA_API_TOKEN` so in-container scripts can hit the Atlassian Jira Cloud REST API (Basic auth = email:api-token). No mount: Atlassian doesn't ship a CLI-tool config file analogous to `gh`/`glab` that holds the API token on disk. 1Password fallback: when `JIRA_API_TOKEN` is unset and `CLAUDE_DOCKER_JIRA_OP_REF` is set to an `op://` reference (e.g. `op://SBP.DataChecks/jira/api-token`), `run.sh` runs `op read` to derive the token. `JIRA_USER_EMAIL` and `JIRA_BASE_URL` aren't secrets and have no op-read fallback — either export them on the host or surface them in-container from your project's env file. Unlike `--ado`, no git credential injection: Jira is a REST API, not a git host. |
| `--supabase` | Forward `SUPABASE_ACCESS_TOKEN` (a Supabase **Personal Access Token**) so the Supabase MCP server — and any in-container script — can reach the Management API at `api.supabase.com`. No mount: Supabase PATs live in a password manager, not in a CLI config file on disk. 1Password fallback: when `SUPABASE_ACCESS_TOKEN` is unset and `CLAUDE_DOCKER_SUPABASE_OP_REF` is set to an `op://` reference (e.g. `op://claude-docker/Supabase RingRecipe PAT/credential`), `run.sh` runs `op read` to derive it — same shape as `--ado`/`--jira`. **Reference it from the MCP server entry as `"${SUPABASE_ACCESS_TOKEN}"`, never as a pasted literal** — see [Supabase MCP server](#supabase-mcp-server---supabase). The project ref is not a secret and belongs in the server's `--project-ref` argument. No git credential injection: Supabase is a REST API, not a git host. |
| `--cloudflare` | Forward `CLOUDFLARE_API_TOKEN` (plus the non-secret `CLOUDFLARE_ACCOUNT_ID` when set) so `wrangler` — and any in-container script — can reach the Cloudflare API. No mount: Cloudflare API tokens live in a password manager, and the one on-disk alternative (`wrangler login`'s OAuth token under `~/.config/.wrangler`) needs a host browser and would persist in the container volume. 1Password fallback: when `CLOUDFLARE_API_TOKEN` is unset and `CLAUDE_DOCKER_CLOUDFLARE_OP_REF` is set to an `op://` reference (e.g. `op://claude-docker/Cloudflare API Token/credential`), `run.sh` runs `op read` to derive it — same shape as `--ado`/`--jira`/`--supabase`. Shorter chain than `--supabase`: wrangler reads the env var directly, so there is no `~/.claude.json` entry that could pin a stale literal — see [Cloudflare and wrangler](#cloudflare-and-wrangler---cloudflare). Pin the CLI to `wrangler@3`: v4 requires Node >= 22 and the image ships Node 20. No git credential injection: Cloudflare is a REST API, not a git host. |
| `--openrouter` | Forward `OPENROUTER_API_KEY` so in-container scripts can reach the OpenRouter API at `openrouter.ai`. No mount and **no CLI fallback**: OpenRouter ships no CLI, so there is no on-disk login to read and the token is the whole auth path. 1Password fallback: when `OPENROUTER_API_KEY` is unset and `CLAUDE_DOCKER_OPENROUTER_OP_REF` is set to an `op://` reference (e.g. `op://claude-docker/openrouter-dev/credential`), `run.sh` runs `op read` to derive it — same shape as `--glab`. **Point it at a low-cap dev key, not the one a deployed Worker uses** — see [OpenRouter](#openrouter---openrouter). No git credential injection: OpenRouter is a REST API, not a git host. |
| `--sonar`    | Forward `SONAR_TOKEN` (plus the non-secret `SONAR_HOST_URL` when set) so in-container scripts can read SonarCloud quality-gate status and measures over the Web API at `sonarcloud.io`. No mount and **no CLI fallback**: `sonar-scanner` takes its token from the environment or a CLI argument and writes no login file, so there is no on-disk second source. 1Password fallback: when `SONAR_TOKEN` is unset and `CLAUDE_DOCKER_SONAR_OP_REF` is set to an `op://` reference (e.g. `op://claude-docker/SonarCloud Token/credential`), `run.sh` runs `op read` to derive it — same shape as `--openrouter`. **Mint a user token, not a project analysis token** — analysis tokens are bound to one project and answer 404 for every other, which is the same answer an unauthorized caller gets for a private project; see [SonarCloud](#sonarcloud---sonar). No git credential injection: SonarCloud is a REST API, not a git host. |
| `--cis`      | Forward `CIS_API_KEY` for the `cis-local` MCP server. 1Password fallback: when `CIS_API_KEY` is unset and `CLAUDE_DOCKER_CIS_OP_REF` is set to an `op://` reference, `run.sh` runs `op read` to derive it — same shape as `--sonar`. Reference it from the MCP entry's env as `"${CIS_API_KEY}"`, never a pasted literal: `~/.claude.json` is on the shared home volume, readable from every box. |
| `--npm-feed` | Set `NPM_FEED_PASSWORD` to the base64 of the `--ado` PAT (the form `.npmrc` `_password` takes) for the sbp-controltower `SBP.Core.UI` feed. Requires `--ado`; the PAT needs Packaging (Read). Reference it from `~/.npmrc` as `_password=${NPM_FEED_PASSWORD}`, never a literal: `~/.npmrc` is on the shared home volume. Unset, npm skips auth for that feed only. |
| `--mepdb`    | Forward `POSTGRES_TEST_URL`, the DSN of the **myEntryPoint brain test Postgres**, so the in-container test suite can reach it. Host env var when set, else `op read` via `CLAUDE_DOCKER_MEPDB_OP_REF` — one of the flags whose op-refs have a **built-in default** (`op://claude-docker/brain-test-postgres/dsn`), because this flag names one specific database rather than a class of service, so `--mepdb` alone is the whole setup. Override by pointing the var elsewhere, or set it to `""` to switch the 1Password path off. No mount: a connection string lives in a password manager, not in a CLI config file on disk. **The DSN embeds the password**, so unlike the token flags this is not a revocable API credential but direct database access for as long as the role exists — see [myEntryPoint test Postgres](#myentrypoint-test-postgres---mepdb). No git credential injection: Postgres is not a git host. |
| `--braindb`  | Forward `BRAIN_TEST_DSN`, the DSN of the **Brain (laslo/brain) test Postgres** (`laslo_brain_test` in its own disposable container, `brain-test-postgres`, not the instance `--mepdb` uses), so Brain's in-container test suite can reach it. Same shape as `--mepdb`: host env var when set, else `op read` via `CLAUDE_DOCKER_BRAINDB_OP_REF`, **defaulted** to `op://claude-docker/laslo-brain-test-postgres/dsn` (the unprefixed `brain-test-postgres` item is myEntryPoint's), `""` switches the 1Password path off. A separate variable from `POSTGRES_TEST_URL`, so both flags can share a launch. The box joins `brain-test-postgres`'s docker network and sees the DSN with its host rewritten to `brain-test-postgres:5432`, so the container must be running at launch; not combinable with `--host-net`. Same DSN caveat — see [myEntryPoint test Postgres](#myentrypoint-test-postgres---mepdb). |
| `--brain`    | Forward `BRAIN_CF_ACCESS_CLIENT_ID` and `BRAIN_CF_ACCESS_CLIENT_SECRET`, the **Cloudflare Access service token for the remote Brain MCP** (`https://brain.karansjet.dev/mcp`), and seed a user-scope `brain` MCP entry that references them, plus a local-scope `family-board` (`https://family.karansjet.dev/mcp`) entry for the dev root only (`cd-dev`); both Access apps admit the same token. **On for every `cd-*` launcher**: `launchers/_lib.sh` exports `CLAUDE_DOCKER_BRAIN=1`. A plain `run.sh` stays opt-in. See [Cloudflare Access MCPs](#cloudflare-access-mcps---brain). |
| `--brain-notion` | Forward `BRAIN_NOTION_TOKEN` and `BRAIN_NOTION_TEST_DATABASE_ID`, the **Brain Notion mirror** integration token and the scratch database it writes to, for Brain's live Notion probe. `cd-brain` bakes it in. The token: host env var when set, else `op read` via `CLAUDE_DOCKER_BRAIN_NOTION_OP_REF`, **defaulted** to `op://claude-docker/brain-notion-token/credential` (a copy in the vault the launcher's service account reads, like `brain-cf-access`; that account is never granted vault `brain`), `""` switches the 1Password path off. The database id is not a secret: put `BRAIN_NOTION_TEST_DATABASE_ID=<id>` in `~/.config/claude-docker/env`. Without it the launch aborts before any `op` call. No mount, no git credential injection. |
| `--rr-e2e`   | Forward the credentials the **RingRecipe live E2Es** need — both fixed test accounts (`E2E_EMAIL`/`E2E_PASSWORD`, `E2E2_EMAIL`/`E2E2_PASSWORD`) plus the non-secret `SUPABASE_URL` and `SUPABASE_ANON_KEY` — so `Flutter/tool/e2e.sh` can sign in. Host env vars when set, else `op read` for the four account fields. The op-refs name an **item**, not a field (`CLAUDE_DOCKER_RR_E2E_OP_ITEM`, `CLAUDE_DOCKER_RR_E2E2_OP_ITEM`), because username *and* password are read from each; both are **defaulted** like `--mepdb`'s, so the flag alone is the whole setup, and either can be set to `""` to switch that account off. The connection pair is never read from 1Password — the URL is a public hostname and the anon key ships inside the deployed web bundle. Deliberately **not** folded into `--supabase`, which carries an account-wide Management-API PAT: different credential, different blast radius — see [RingRecipe live E2Es](#ringrecipe-live-e2es---rr-e2e). No git credential injection: Supabase is a REST API, not a git host. |
| `--hetzner-infra` | Forward `HCLOUD_TOKEN`, a **Hetzner Cloud Read & Write API token**, for infrastructure changes to the myEntryPoint Hetzner project — creating the server, firewall changes, restore drills. Read by the `hcloud` CLI and the Terraform/OpenTofu `hcloud` provider. Host env var when set, else `op read` via `CLAUDE_DOCKER_HETZNER_OP_REF`, **defaulted** to `op://claude-docker-infra/hcloud-mep/token` — a **separate vault, read with a separate service account** whose token sits in `CLAUDE_DOCKER_HETZNER_OP_TOKEN_FILE` (default `~/.config/op/infra-service-account-token`). Every other flag in the same launch still reads with the everyday account, so `cd-mep --yolo --hetzner-infra` just works. **Blast radius:** the token can delete the live server *and its backups*; that is why it is kept out of the `claude-docker` vault (cheap-to-rotate, disposable-resource secrets only) and why no launcher bakes the flag in — add it per session, only for infra work. See [Hetzner Cloud infrastructure](#hetzner-cloud-infrastructure---hetzner-infra). No git credential injection: Hetzner is a REST API, not a git host. |
| `--claude-auth` | Share the **host Claude login** with the container: mount a **staging copy** of `<config-dir>/.credentials.json` over `/home/claude/.claude/.credentials.json`, kept in **two-way sync** with the host file every 5 seconds (under a lock) while the box runs, so host re-logins and in-box token refreshes reach each other without a relaunch. Without this flag the container keeps its *own* login in the `claude-code-home` volume, which diverges from the host — a host re-login rotates the account token and the container's stored token gets revoked, surfacing as a `401 Invalid authentication credentials` / "Please run /login". A staging copy is used because a single-file bind mount pins the host file's inode (a host `/login` replaces the file, leaving the box a dead token) and Claude Code refuses credentials via a symlink. **Security:** unchanged — a `--yolo` container can read **and write** your real Claude credential, so a prompt-injected file in a mounted workspace could exfiltrate or invalidate it; that's why it's opt-in and off by default. Source dir follows `--claude-dir` / `CLAUDE_DOCKER_CONFIG_DIR`; fails loudly if the host has never logged in. |

Combine as needed: `claude-docker --aws --gh ~/repo`.

### Other hardening flags

| Flag            | Effect |
|-----------------|--------|
| `--ephemeral`   | Skip the `claude-code-root` and `claude-code-home` named volumes. No Claude OAuth token, `gh` login, or conversation history persists across runs. Use for one-shot sessions on untrusted workspaces. |
| `--ro`          | Mount every workspace read-only. Code review / audit mode. |
| `--tools`       | Mount **this launcher's own directory** read-**write**. By default, if a broad mount (e.g. all of `C:\dev`) sweeps the launcher dir in (under `tools/`), that one directory is overlaid **read-only** so an in-container `--yolo` process can't rewrite the host launcher or its shipped hooks and have the host execute them next start. Only the launcher dir is pinned — the rest of the workspace, including everything else under `tools/`, stays writable. See [Threat model](#threat-model). Pass `--tools` only when editing the launcher itself from inside the container. |
| `--iterm`       | Wrap `claude` in `tmux -CC` for native iTerm2 split-pane teammates (macOS + iTerm2). See [Split-pane agent teams](#split-pane-agent-teams). |
| `--tmux`        | Wrap `claude` in plain tmux. Teammates render as tmux splits in one terminal tab. Works anywhere. |
| `--host-net`    | Run the container on the **host network** (`docker run --network host`) instead of the default bridge. For corporate VPNs that lower the host uplink MTU below Docker's bridge MTU: Docker Desktop's bridge egress then drops oversized TLS handshake packets, which shows up as a bogus certificate/connection error (`UNKNOWN_CERTIFICATE_VERIFICATION_ERROR`) despite a valid login. **Trade-off:** the container loses network isolation and can reach host localhost and LAN services (with WSL2 mirrored networking, the Windows localhost). Filesystem sandbox, dropped caps and no-new-privileges are unchanged. `CLAUDE_DOCKER_NETWORK` sets any docker network name (the flag is `host`); the statusline shows `net:<network>`. |
| `--no-bus`      | Skip the **agent-bus** mailbox for this launch. When `CLAUDE_DOCKER_BUS_DIR` names an existing host dir (the `launchers/` set it to `<dev-root>/.agent-bus`), each box gets **its own** mailbox only: `<bus>/<key>` at `/bus` read-write, with `<bus>/<key>/in` overlaid **read-only**. `<key>` is the first workspace's path relative to the bus dir's parent, `/` → `.` (`laslo/ringrecipe` → `laslo.ringrecipe`). The box can post to the host and read host replies, but cannot see other boxes' mail or plant mail "from the host" for its next session. Sets `AGENT_BUS_DIR=/bus` and `AGENT_BUS_SELF=<key>` in the container, plus `SLACK_OUTBOX_QUEUE=/bus/.slack-outbox/queue`, a queue the host Slack broker watches. Applies under `--ro` and `--ephemeral` too. If `CLAUDE_DOCKER_BUS_DIR` doesn't exist, or the key isn't a safe name (`[A-Za-z0-9._-]`, no leading dot), the launch warns and goes on without a mailbox. Agent side: the `agent-bus` skill in `lujvari/kits` (`kits/comms`). |
| `--stage PROJECT` | Let the box run **PROJECT's compose stack** through the host stage broker (`tools/stage-broker` under the dev root), with no Docker socket in the box. Just before `docker run` the launcher registers the box's mailbox key for PROJECT (`stage_broker.py register`), and the box gets `STAGE_QUEUE=/bus/.stage`, a request queue inside its own mailbox. On exit, including a closed terminal, the EXIT trap runs `stage_broker.py teardown <key>`: stack and volumes removed, registration dropped. Refused when a live box already has the key (a held `~/.cache/claude-docker/locks/stage-<key>.lock`, or a running container labelled `claude-docker.bus-key=<key>`); with neither, a leftover registration from a crash is torn down first. Needs the mailbox (not with `--no-bus`) and `CLAUDE_DOCKER_STAGE_BROKER`, which the `launchers/` set to the owner-pinned copy `~/.stage-broker/bin/stage_broker.py` (made by `stage_broker.py install`; a missing copy fails the launch naming that command). Each staged launch starts a detached `stage_broker.py watch --idle-exit 600` (log `~/.stage-broker/watch.log`); a second one exits at once, and the serving one exits ten minutes after the last box. The broker needs `stacks/PROJECT/stage.json` on the host. **Without `--stage`** the launcher runs `stage_broker.py lookup` on the first workspace and stages the box for the stack whose `project_dir` it is; if that staging fails (no pinned copy, key held by a live box, registration refused) it warns once and launches without stage. Code: `lib/stage.sh`. |
| `--no-stage` | Skip that lookup: no stage unless `--stage` is given. |
| `--cwd DIR` | Start claude in **DIR, relative to the first workspace**, instead of at its root, e.g. `cd-ct --cwd SBP.DataChecks`. For a workspace that groups several repos: project config such as `.claude/settings.local.json` (the execute-run guard) is looked up from the start dir. Mounts, box key and mailbox stay the same. DIR is resolved with symlinks followed and must stay inside the first workspace; absolute paths and `..` are refused before anything launches. Tests: `lib/test_cwd.py`. |

Example — review-only session on an untrusted repo, zero creds, no persistence:

```bash
claude-docker --ephemeral --ro ~/untrusted-repo
```

In-container YOLO narrows the blast radius compared to running on the host, but see [Threat model](#threat-model) for what it does and doesn't protect.

### Resuming sessions across workspaces

Conversation history persists in the shared `claude-code-home` volume (skipped under `--ephemeral`), so `claude --resume` followed by `Ctrl+A` lists sessions from every workspace you've ever used — not just the one you're currently in.

## Features

The base image holds what every box needs. Every other tool is a feature under [`features/`](features/), and `run.sh` composes the image a box runs on from the base plus the features it names (spec 0014):

```bash
claude-docker --with flutter ~/rr               # base + flutter, and chrome, which flutter requires
claude-docker --with dotnet,sql --with go ~/x   # lists unite; sql would bring dotnet anyway
claude-docker --with full ~/x                   # every feature: the old all-in-one tool set
```

A launch that names no feature gets the base only. Each `cd-*` launcher passes its own list before `"$@"`, so a one-off extra unites with it: `cd-rr --with go -- --continue`. An unknown name stops the launch before anything is built, naming the bad value and printing the catalog. Credential flags add the feature whose CLI they serve, with no `--with`: `--aws` adds `aws`, `--ado` and `--ado-admin` add `azure`, `--tfe` and `--tofu` add `terraform`. Features come from the command line only, never from a file in a workspace, so nothing a box writes widens its next launch.

| Feature | What it brings | Requires |
|---|---|---|
| `android` | OpenJDK 17 (headless), Gradle at `/opt/gradle-<version>`, the Android SDK at `/opt/android-sdk` (`ANDROID_HOME`, `ANDROID_SDK_ROOT`) with cmdline-tools, platform-tools, `platforms;android-34` and `build-tools;34.0.0`, all on PATH | |
| `aws` | AWS CLI v2 (`aws`, `aws_completer`) | |
| `azure` | `az` (azure-cli from Microsoft's apt repo, unpinned) | |
| `chrome` | Chrome for Testing and its matching `chromedriver` under `/opt/chrome`, a `google-chrome` wrapper (`--no-sandbox`; the container is the boundary), the libraries Chrome loads, and `CHROME_EXECUTABLE`. x86_64 only: elsewhere the tree is empty | |
| `dotnet` | .NET SDKs 8, 9 and 10 (with their runtimes) under `DOTNET_ROOT=/opt/dotnet`, ICU, `~/.dotnet/tools` on PATH; see [.NET and private NuGet feeds](#net-and-private-nuget-feeds) | |
| `flutter` | The Flutter SDK and `dart` at `/opt/flutter`, web-first (below) | `chrome` |
| `go` | Go at `/usr/local/go`, `GOPATH=/home/claude/go` with its `bin` on PATH | |
| `playwright` | Playwright for Python in the system `python3`, pinned with hashes to the bundled Chrome's major version | `chrome` |
| `sql` | `sqlcmd` (go-sqlcmd) and `sqlpackage` | `dotnet` |
| `terraform` | `tfenv` and `tofuenv`, with their `terraform` / `tofu` dispatcher shims; see [Terraform Cloud workflow](#terraform-cloud-workflow) | |

Each tool sits at the path and with the environment it had in the all-in-one image. Feature notes:

- **flutter.** Web is enabled and its engine artifacts are precached at build (offline-ready); `chrome` supplies the headless browser for `flutter test --platform chrome` and web runs, and its `chromedriver` lets `flutter drive` run `integration_test/` targets. The mobile engine artifacts are pruned to keep the image lean, so with `android` too `flutter build apk` re-fetches its engine at first use. On aarch64 the SDK is a git clone at the same tag, since Flutter publishes no arm64 Linux tarball.
- **playwright.** Launch the bundled browser with `p.chromium.launch(executable_path=os.environ["CHROME_EXECUTABLE"])` instead of `playwright install`; the build fails when Playwright's Chromium major differs from Chrome's. x86_64 only, like Chrome.
- **dotnet.** An SDK can only build target frameworks it knows and real solutions mix them; SDK 8 alone fails `net9.0` restore with `NETSDK1045`, which `dotnet list package --vulnerable` reports as an empty result rather than an error. Without the ICU runtime every `dotnet` call dies at startup with a misleading `System.Console.get_OutputEncoding` stack.

**Inside a box.** `claude-docker-features` prints the catalog and the features this box holds (`run.sh` passes both as `CLAUDE_DOCKER_FEATURE_CATALOG` and `CLAUDE_DOCKER_FEATURES`, so neither goes stale in an image). A session that lacks a catalog tool asks the owner for a relaunch with `--with <feature>`; a tool not in the catalog is a request to the tooling box (`cd-tools`).

**Build and reuse.** The composed image is tagged `claude-code-box:<12 hex>`, a hash over the composed Dockerfile (which names the base by image id) and every file of the resolved features. When that tag exists the launch runs it with no build and no network. Otherwise it runs one `docker build` whose only context is `features/`: no secret, no `--build-arg`, no workspace, no volume. With a TTY the output goes to the terminal; it always goes to `~/.cache/claude-docker/build-<hash>.<pid>.log` (kept 7 days). Before building, the launch prints one line saying why: which features' recipes changed, which were added, or that the base changed. Every build stage starts from a shared `fetch` stage, never from the base, so a base rebuild (a Claude Code bump) reuses each feature's download from the build cache, and one feature set reuses the stages another set already built. Boxes with the same set share one image. A recipe edit takes effect at the next launch of a box that names the feature, with no manual `docker build`; only the base is built by hand.

**Failed build: last good image.** `~/.config/claude-docker/images/<box key>` (host side, outside every mount; the box key is the agent-bus key, or the bare basename outside the dev root) records the last image that built for the box, with its base id, features and recipe hashes. A failed build leaves no image under the new tag. The launch names the failing feature, prints the end of its log, then starts the box on its last good image with one line naming what is missing or stale; `claude-docker-features` then lists what that image holds. With no last good image it exits non-zero. After a successful build, `claude-code-box:*` and `claude-code-base:*` tags that no state file or in-flight build names are removed (`docker rmi`, which refuses an image a container still uses), and state files untouched for 30 days go first.

**Adding a feature.** Make `features/<name>/` (lowercase letters, digits and `-`; a `_` prefix is not a feature). The catalog is the directory listing, so there is nothing else to register.

- `stage.Dockerfile`: appended after `FROM fetch AS feat-<name>`. Downloads and installs the tool into the path it will have in the box, pinned by an `ARG` version and checked against an `ARG` hash. `fetch` is the pinned Ubuntu base with `ca-certificates`, curl, unzip, xz-utils, git and python3 (`features/_fetch.Dockerfile`); install anything else the stage needs in the stage. Keep per-architecture checks, and when the tool does not exist for the build architecture create its path empty so the `COPY` still works.
- `final.Dockerfile`: appended after `FROM <previous> AS final-<name>`, run as root with `HOME=/nonexistent`. `COPY --link --from=feat-<name>` the tree, with `--chown=1000:1000` only when the tool writes inside its own tree at runtime; then its `ENV` lines and the few system steps (apt with the cache mounts the other recipes use, `/usr/local/bin` symlinks, system git config). The chain ends with a check that nothing under `/home/claude` is root-owned, which fails the build.
- `requires` (optional): other feature names, one per line or comma separated.

**Rollback.** The pre-0014 all-in-one image is tagged `claude-code:monolith` on the host. `export CLAUDE_DOCKER_COMPOSE=off` makes `run.sh` run the image as given and ignore `--with` (the box sees `CLAUDE_DOCKER_FEATURES=off`); with `export CLAUDE_DOCKER_IMAGE=claude-code:monolith` too, that is the pre-0014 behaviour exactly. Export both in the shell, not the env file: the image is read before the env file loads. Both are temporary and go away once composed images have run for a week.

## Host config parity

On every run, these items are bind-mounted read-only into the container at the equivalent `/home/claude/` path. Symlinks are resolved: `agents/`, `skills/` and `commands/` are staged with `cp -RL`; the rest are mounted directly, so a link inside `~/.inat/rules/` would not resolve.

| Item                              | Purpose                             |
|-----------------------------------|-------------------------------------|
| `~/.claude/agents/`               | custom agent definitions            |
| `~/.claude/skills/`               | custom skills                       |
| `~/.claude/commands/`             | slash commands                      |
| `~/.claude/CLAUDE.md`             | global preferences (`gprefs`)       |
| `~/.claude/statusline-command.sh` | statusline renderer                 |
| `~/.inat/rules/`                  | inat user rules (`inat --user`)     |

**Time zone.** A box runs on the host's zone, not UTC: `run.sh` passes `TZ` from the zone `/etc/localtime` links to (WSL follows Windows), so `date`, hook timestamps and the Claude Code UI match the Windows clock. Pin a zone for every box with `CLAUDE_DOCKER_TZ=Europe/Amsterdam` in `~/.config/claude-docker/env`; an unusable value falls back to UTC with a warning (spec 0027).

`~/.inat/rules/` is looked up beside the real config dir: with `--claude-dir=PATH`, or a `~/.claude` that links to `C:`, it is `PATH/../.inat/rules`. Only `rules/` is mounted; `config.json` and the cache stay on the host. If it is missing while `CLAUDE.md` points at `~/.inat/rules/`, `run.sh` warns and launches without it.

For `settings.json`, maintain a dedicated `~/.claude/settings.docker.json` (any valid Claude `settings.json` schema). It is bind-mounted read-only as a *seed* and the entrypoint copies it onto a writable `/home/claude/.claude/settings.json` on every container start. This keeps the on-start default in sync with `settings.docker.json` while letting in-session writes like `/effort` succeed (a read-only single-file bind mount can't be written, which previously surfaced as `EBUSY`); `settings.json` sits on the shared `claude-code-home` volume, so such live changes reach every running box and reset to the seed on the next container start. Keeping it separate from your host `settings.json` avoids dragging macOS-only keys (`sandbox`, `env.SSL_CERT_FILE`, `enabledPlugins`) or host-filesystem `hooks` into the container. See [`examples/settings.docker.json`](examples/settings.docker.json) for a starting point.

The example sets `env.CLAUDE_CODE_SUBAGENT_MODEL` to `sonnet` (spec 0019). A subagent started without a model then runs on Sonnet rather than inheriting the main session's model. This covers general-purpose agents, agent-team teammates, Workflow agents, and the agents built-in skills such as `/code-review` start. A model named in the Agent call or in an agent definition's `model:` still wins. The built-in Explore and Plan agents say `model: inherit` and stay on the main model. To turn it off, delete the entry from the seed: the settings value beats one set in the shell or passed with `run.sh -e`. Its `permissions.allow` holds only `Read` rules for the box's own config (`~/.claude/skills`, `~/.inat/rules`, `~/.claude/CLAUDE.md`): Claude Code already runs plain read-only commands inside the workspace without asking, and every deny rule still wins over these.

### Git identity

`user.name` and `user.email` from your global git config (`~/.gitconfig`) are forwarded automatically as `GIT_AUTHOR_NAME`/`GIT_AUTHOR_EMAIL`/`GIT_COMMITTER_NAME`/`GIT_COMMITTER_EMAIL` so in-container `git commit` works out of the box with your real identity — no `git -c user.email=...` dance, no wrong-author commits. Not gated by a flag: identity is already public on every commit you've made. Signing keys, credential helpers, aliases, and hooks are NOT forwarded — those are host-specific (keychains, absolute paths) and would misfire inside the container.

### Statusline tag for active opt-ins

`run.sh` exports `CLAUDE_DOCKER_FLAGS` into the container with the comma-separated list of active opt-ins (`gh`, `aws`, `glab`, `tfe`, `tofu`, `ado`, `ado-admin`, `jira`, `supabase`, `cloudflare`, `openrouter`, `sonar`, `cis`, `npm-feed`, `mepdb`, `braindb`, `brain`, `brain-notion`, `rr-e2e`, `hetzner-infra`, `auth`, `net:<network>`, `ephemeral`, `ro`) and wraps the host statusline script: your personal statusline stays on line 1, unchanged, and a yellow `docker:<flags>` tag goes on a second line below it, so a box with many opt-ins doesn't push the host line across the screen. `--yolo` / `--dangerously-skip-permissions` is not surfaced here — Claude Code's own mode indicator already makes it obvious. The second line appears only when a tag is set; with no opt-ins the wrapper is a passthrough, so your statusline stays one line, unchanged, on a plain `claude-docker ~/repo`. The same line also carries the idle-handoff markers `cold` and `handoff ready` when they apply and the hooks are wired in `settings.json` (see [Idle auto-handoff](#idle-auto-handoff-idle-handoff)).

Boxes run as the unprivileged `claude` user (uid/gid 1000, `HOME=/home/claude`) under `--cap-drop ALL` and `no-new-privileges`; the image also sets `IS_SANDBOX=1`, marking the container as the sandbox for `--yolo` / `--dangerously-skip-permissions`. See [Threat model](#threat-model) below and [Box user](#box-user-uid-1000) for the layout.

## Auth model

Credentials are opt-in per run (see [Credential opt-in](#credential-opt-in) above). When enabled:

| Flag         | Source                                                      |
|--------------|-------------------------------------------------------------|
| `--gh`       | In-container `gh auth login` persists via `claude-code-root` volume (host macOS Keychain is not reachable), but is only visible when `--gh` is passed — otherwise `/home/claude/.config/gh/` is masked by a tmpfs. Host `GH_TOKEN`/`GITHUB_TOKEN` env vars are forwarded when set; if neither is set, `run.sh` falls back to `gh auth token` on the host, or — when `CLAUDE_DOCKER_GITHUB_OP_REF` is set — `op read` on the host (the op-ref takes precedence and skips the `gh auth token` fallback, keeping 1Password the single source of truth). The forwarded token also drives a system-level git **credential helper** for each authenticated GitHub host (enumerated from `~/.config/gh/hosts.yml`, default `github.com`) so in-container `git clone https://github.com/<priv>` works without extra setup — the token is read from the env var at auth time and stays out of git's URL output. See [Private git module fetch](#private-git-module-fetch). |
| `--glab`     | **No config mount and no on-disk login read**: `/home/claude/.config/glab-cli/` is *always* tmpfs-masked (not gated on `--glab`), so no persisted in-container `glab auth login` can act as a credential source. GitLab auth is **token-only** — host `GITLAB_TOKEN` when set, else `op read` via `CLAUDE_DOCKER_GITLAB_OP_REF`; with neither, `--glab` has no GitLab auth (deliberate, so you mint a proper 1Password-backed token). The token drives a system-level git **credential helper** for each GitLab host in `CLAUDE_DOCKER_GITLAB_HOSTS` (set explicitly, default `gitlab.com`; never read from the host glab config, which once put gitlab.com in the list and offered the SBP token there). `GITLAB_HOST` is forwarded too, as glab's default host. The SBP launchers (`cd-cis`, `cd-inat`, `cd-asr`, `cd-ta`, `cd-apg`) set both to `sbp.gitlab.schubergphilis.com` so in-container `git clone https://<your-gitlab>/<priv>` works — the token stays out of git's URL output. See [Private git module fetch](#private-git-module-fetch). |
| `--aws`      | Read-only bind-mount of `~/.aws/config` and `~/.aws/sso/` only. Host `~/.aws/credentials` (long-lived keys) and `~/.aws/cli/cache/` are **not** exposed. No ambient `AWS_*` is forwarded (see the opt-in table above for why). Static IAM keys are collected from host env or `CLAUDE_DOCKER_AWS_OP_REF` (`op read`, canonical sub-fields `access_key_id` / `secret_access_key` / `session_token` / `region`, mirroring `--ado` / `--jira`) and passed to the container under `CLAUDE_DOCKER_AWS_STATIC_*` transport vars, which `entrypoint.sh` materializes into a named profile in the container-local `~/.aws/credentials` (writable overlay, `chmod 600`, discarded on `--rm` exit — never the host file), then unsets. SSO sessions still require the host-side `aws sso login` + mounted cache; the static-key flow covers IAM-user keys (or pre-exported STS bundles), not SSO. |
| `--tfe`      | Read-only bind-mount of `~/.terraform.d/credentials.tfrc.json` when present (the file `terraform login` writes). Host `TF_TOKEN_app_terraform_io` forwarded when set. Any in-container `terraform login` state is likewise only visible under `--tfe` (or `--tofu`); without either flag `/home/claude/.terraform.d/` is masked by a tmpfs. |
| `--tofu`     | Read-only bind-mount of `~/.tofurc` (OpenTofu CLI config) when present, plus the shared TFC credentials file mount and env-var forwarding from `--tfe` (OpenTofu and Terraform share `~/.terraform.d/credentials.tfrc.json` and `TF_TOKEN_<host>`). The `/home/claude/.terraform.d/` tmpfs mask is suppressed when *either* `--tfe` or `--tofu` is set — they grant equivalent visibility to the shared credentials file. `~/.tofurc` itself is not masked when the flag is off (CLI config, not credentials). |
| `--ado`      | Host `AZURE_DEVOPS_EXT_PAT` forwarded when set. No mount: Azure DevOps doesn't have a CLI-tool config file analogous to `gh`/`glab` that holds the PAT on disk in a stable location. The forwarded token drives a system-level git **credential helper** for each host in `CLAUDE_DOCKER_ADO_HOSTS` (default `dev.azure.com`) so in-container `git clone https://dev.azure.com/<org>/<priv>` works without extra setup — the token is read from the env var at auth time and stays out of git's URL output. See [Private git module fetch](#private-git-module-fetch). Persisted `az devops` state (`~/.azure/azuredevops`, `~/.azure-devops`) is tmpfs-masked in every box except a default `--ado` one. |
| `--ado-admin` | Host `AZURE_DEVOPS_ADMIN_PAT` forwarded when set, else `op read` via `CLAUDE_DOCKER_ADO_ADMIN_OP_REF` (e.g. `op://claude-docker/AzureDevOps PAT ADMIN/credential`). No git helper, no `az devops` wiring — only a caller that names the variable gets admin rights. |
| `--jira`     | Host `JIRA_USER_EMAIL` / `JIRA_BASE_URL` / `JIRA_API_TOKEN` forwarded when set. No mount: Atlassian Cloud doesn't expose the API token on disk via a CLI tool with a stable config-file path. 1Password fallback for the token alone via `CLAUDE_DOCKER_JIRA_OP_REF` (`op read` on the host), mirroring `--ado`. No git credential injection: Jira is a REST API, not a git host. |
| `--supabase` | Host `SUPABASE_ACCESS_TOKEN` forwarded when set, else `op read` via `CLAUDE_DOCKER_SUPABASE_OP_REF`. No mount: Supabase has no CLI-tool config file that holds a PAT on disk in a stable location. With neither the env var nor an op-ref, `--supabase` grants no Supabase auth. No git credential injection: Supabase is a REST API, not a git host. |
| `--cloudflare` | Host `CLOUDFLARE_API_TOKEN` forwarded when set, else `op read` via `CLAUDE_DOCKER_CLOUDFLARE_OP_REF`; the non-secret `CLOUDFLARE_ACCOUNT_ID` is forwarded when set. No mount and no `wrangler login`: the OAuth flow needs a host browser and the token it writes would persist in `claude-code-root`. With neither the env var nor an op-ref, `--cloudflare` grants no Cloudflare auth. Run wrangler as `npx wrangler@3` — v4 needs Node >= 22, the image has Node 20, and its startup error mimics a broken flag. No git credential injection: Cloudflare is a REST API, not a git host. |
| `--openrouter` | Host `OPENROUTER_API_KEY` forwarded when set, else `op read` via `CLAUDE_DOCKER_OPENROUTER_OP_REF`. No mount and no CLI fallback: OpenRouter has no CLI, so nothing on disk can act as a second token source. With neither the env var nor an op-ref, `--openrouter` grants no OpenRouter auth. Keep the forwarded key a separate low-cap one from any production key — spending caps are per key. No git credential injection: OpenRouter is a REST API, not a git host. |
| `--sonar`    | Host `SONAR_TOKEN` forwarded when set, else `op read` via `CLAUDE_DOCKER_SONAR_OP_REF`; the non-secret `SONAR_HOST_URL` is forwarded when set, unset meaning the caller targets `https://sonarcloud.io`. No mount and no CLI fallback: `sonar-scanner` keeps no on-disk login, so nothing can act as a second token source. With neither the env var nor an op-ref, `--sonar` grants no SonarCloud auth — and an unauthenticated read of a private project answers **404, not 401**, so a missing token looks like a missing project. No git credential injection: SonarCloud is a REST API, not a git host. |
| `--cis`      | Host `CIS_API_KEY` forwarded when set, else `op read` via `CLAUDE_DOCKER_CIS_OP_REF`. No mount. Without the flag the `cis-local` MCP entry sees the literal `${CIS_API_KEY}` and fails to authenticate. |
| `--npm-feed` | Derived from the box's `AZURE_DEVOPS_EXT_PAT`; no op-ref of its own. Without the flag npm leaves the `${NPM_FEED_PASSWORD}` reference unexpanded and reaches the feed unauthenticated; other registries are unaffected. |
| `--mepdb`    | Host `POSTGRES_TEST_URL` forwarded when set, else `op read` via `CLAUDE_DOCKER_MEPDB_OP_REF`, which defaults to `op://claude-docker/brain-test-postgres/dsn` — no host-side configuration needed for the myEntryPoint case. No mount: Postgres has no CLI-tool config file holding a DSN on disk in a stable location (`~/.pgpass` is neither forwarded nor parsed). Setting `CLAUDE_DOCKER_MEPDB_OP_REF=""` disables the 1Password path, leaving the host env var as the only source. No git credential injection: Postgres is not a git host. |
| `--braindb`  | Host `BRAIN_TEST_DSN` forwarded when set, else `op read` via `CLAUDE_DOCKER_BRAINDB_OP_REF`, which defaults to `op://claude-docker/laslo-brain-test-postgres/dsn`. Otherwise identical to `--mepdb`: no mount, `""` disables the 1Password path, no git credential injection. In the box the DSN's host and port become `brain-test-postgres:5432`; credentials are unchanged. |
| `--brain`    | The host vars are forwarded when set. Otherwise `run.sh` runs `op read` on `CLAUDE_DOCKER_BRAIN_CF_ID_OP_REF` / `CLAUDE_DOCKER_BRAIN_CF_SECRET_OP_REF`, which default to `op://claude-docker/brain-cf-access/username` and `.../credential`, one read per half. Fails closed like the others. The box service account reads vault `claude-docker` only and is never granted vault `brain`. |
| `--brain-notion` | Host `BRAIN_NOTION_TOKEN` forwarded when set, else `op read` via `CLAUDE_DOCKER_BRAIN_NOTION_OP_REF` (default `op://claude-docker/brain-notion-token/credential`). `BRAIN_NOTION_TEST_DATABASE_ID` comes from the env or the env file only, and its absence aborts the launch with a message naming the env file, not the 1Password advice of the credential gate. |
| `--rr-e2e`   | Host `E2E_EMAIL` / `E2E_PASSWORD` / `E2E2_EMAIL` / `E2E2_PASSWORD` forwarded when set, else `op read` per field from the items named by `CLAUDE_DOCKER_RR_E2E_OP_ITEM` and `CLAUDE_DOCKER_RR_E2E2_OP_ITEM` (defaulted to `op://claude-docker/RingRecipe e2e account` and `.../RingRecipe e2e2 account`); each item is read twice, for `/username` and `/password`. `SUPABASE_URL` and `SUPABASE_ANON_KEY` are forwarded from the host when set and have **no** 1Password path — neither is a secret. No mount, and the reading cannot happen where the E2Es run: the container has neither `op` nor a 1Password identity. Setting an `_OP_ITEM` to `""` disables that account's 1Password path. No git credential injection: Supabase is a REST API, not a git host. |
| `--hetzner-infra` | Host `HCLOUD_TOKEN` forwarded when set, else `op read` of `CLAUDE_DOCKER_HETZNER_OP_REF` (default `op://claude-docker-infra/hcloud-mep/token`) with `OP_SERVICE_ACCOUNT_TOKEN` taken from `CLAUDE_DOCKER_HETZNER_OP_TOKEN_FILE` for that one read only — set inside the subshell that reads, so neither service-account token reaches the container or any other read. A missing or empty token file aborts the launch like a failed read, and so does one that doesn't start with `ops_` (every 1Password service-account token does; anything else is most likely the Hetzner API token pasted into the wrong file). Setting the file var to `""` reads with the everyday account instead; setting the ref to `""` disables the 1Password path. No mount: Hetzner tokens are not kept on disk by any CLI the container could reuse. |

### Supabase MCP server (`--supabase`)

The official Supabase MCP server reads its credential from `SUPABASE_ACCESS_TOKEN`. Register it in the **user** scope (`~/.claude.json`, persisted in the `claude-code-root` volume) and point its `env` at the forwarded variable rather than at the token itself:

```json
"supabase": {
  "type": "stdio",
  "command": "npx",
  "args": ["-y", "@supabase/mcp-server-supabase@latest", "--project-ref=<REF>"],
  "env": { "SUPABASE_ACCESS_TOKEN": "${SUPABASE_ACCESS_TOKEN}" }
}
```

Claude Code expands `${VAR}` in an MCP `env` value from the container environment when it spawns the server (verified on 2.1.236), so `--supabase` + the op-ref is the whole chain: 1Password holds the PAT, `run.sh` reads it on the host at launch, and the MCP server receives the current value every session.

**Do not paste the PAT in as a literal.** `~/.claude.json` lives in the persistent `claude-code-root` volume, so a literal survives every relaunch and cannot see a rotation in 1Password. Rotate the PAT and the sandbox keeps answering `401 Unauthorized` with a token that no longer exists while 1Password holds a working one — and restarting never helps, because the literal *is* the source. With `"${SUPABASE_ACCESS_TOKEN}"` the value is re-read from 1Password at every launch, so a rotation needs no in-container edit at all.

### Cloudflare Access MCPs (`--brain`)

The remote Brain MCP and family-board's agent MCP both sit behind Cloudflare
Access service auth, and both Access policies admit the same `claude-docker`
service token. Every box started by a `cd-*` launcher gets Brain with no manual
step; family-board appears only in the dev-root session (`cd-dev`):

1. `run.sh` resolves the two halves of the Access service token into
   `BRAIN_CF_ACCESS_CLIENT_ID` and `BRAIN_CF_ACCESS_CLIENT_SECRET`.
2. If `~/.claude.json` lacks `brain`, `entrypoint.sh` adds it at user scope
   (below). In a box that mounts the dev root at `/workspaces/dev`, it adds
   `family-board` the same way but at local scope for that project, so only a
   session started in `/workspaces/dev` sees it; the entry is identical but for
   `"url": "https://family.karansjet.dev/mcp"`. Every start also removes an
   old user-scope `family-board` entry, which images built before spec 0018
   still add back:

```json
"brain": {
  "type": "http",
  "url": "https://brain.karansjet.dev/mcp",
  "headers": {
    "CF-Access-Client-Id": "${BRAIN_CF_ACCESS_CLIENT_ID}",
    "CF-Access-Client-Secret": "${BRAIN_CF_ACCESS_CLIENT_SECRET}"
  }
}
```

Only the placeholders are written to the file. Claude Code expands `${VAR}` in
HTTP `headers`; this was checked in 2.1.304. So a token rotation needs nothing
more than a relaunch.

`~/.claude.json` is shared by every box, so the `brain` entry is never
removed. A box started without `--brain` therefore warns `Missing environment
variables` for it, and its requests get a 403. Hiding family-board from other
boxes hides its tools only: every box holds the token its Access app admits. The `BRAIN_` prefix on the
variables predates family-board; the token is the box's, not Brain's.

The host reaches Brain differently: it uses a `headersHelper` that reads
`~/.config/brain`.

### Cloudflare and wrangler (`--cloudflare`)

`wrangler` reads `CLOUDFLARE_API_TOKEN` — and, when the token grants access to more than one account, `CLOUDFLARE_ACCOUNT_ID` — straight from the environment, so `--cloudflare` is the entire chain. Nothing sits in between: no MCP entry, no config file, no on-disk login.

```bash
# ~/.config/claude-docker/env
CLAUDE_DOCKER_CLOUDFLARE_OP_REF="op://claude-docker/Cloudflare API Token/credential"
# Not a secret; omit for single-account tokens. Keep the note on its own line:
# values are read literally, so a trailing `# ...` would land inside the value.
CLOUDFLARE_ACCOUNT_ID="<account-id>"
```

```bash
claude-docker --cloudflare ~/repo
npx wrangler@3 whoami      # in-container: authenticated as the token's identity
```

**Pin `wrangler` to v3 inside the container.** The image ships Node 20 (`NODE_VERSION` in the `Dockerfile`) and wrangler 4.x declares `engines.node: ">=22.0.0"`, so a bare `npx wrangler` — which resolves to `latest` — aborts with a Node-version error *before* it ever reads the token. That failure looks like a broken `--cloudflare`, but the credential chain is fine; only the CLI is too new. `wrangler@3` (3.114.17, `engines.node: ">=16.17.0"`) runs on Node 20 and still supports Pages deploys:

```bash
npx wrangler@3 pages deploy <build-dir> --project-name=<project>
```

Every deploy keeps its own immutable preview URL, so rolling back is picking an earlier deployment in the Cloudflare dashboard. Raising `NODE_VERSION` to 22 is the other way out; until then the `@3` pin is load-bearing, not cosmetic.

**Do not run `wrangler login` in the container.** The OAuth flow needs a host browser, and the token it writes lands under `/home/claude` — the persistent `claude-code-root` volume — where it survives every relaunch and keeps being presented long after the 1Password value has rotated. That is the same trap the pasted Supabase MCP literal set (above). The env-var path re-reads 1Password at every launch, so a rotation needs no in-container change at all.

Least-privilege applies as everywhere else: the resolved token is readable inside the container, so scope it in Cloudflare's token editor to the accounts, zones, and permissions the work actually needs, and give it an expiry.

### OpenRouter (`--openrouter`)

OpenRouter authenticates with a bearer token read straight from `OPENROUTER_API_KEY`, so `--openrouter` is the entire chain: 1Password holds the key, `run.sh` reads it on the host at launch, the container gets the current value. Nothing sits in between — no MCP entry, no config file, no CLI login (OpenRouter ships no CLI, so unlike `--gh` there is no on-disk fallback to deliberately leave out).

```bash
# ~/.config/claude-docker/env
CLAUDE_DOCKER_OPENROUTER_OP_REF="op://claude-docker/openrouter-dev/credential"
```

```bash
claude-docker --openrouter ~/repo
# in-container: 200, plus the key's `limit` / `limit_remaining`
curl -s -H "Authorization: Bearer $OPENROUTER_API_KEY" https://openrouter.ai/api/v1/key
```

**Use two keys, and forward only the cheap one.** A key handed to `docker run -e` is visible in host process listings and can reach shell history and session transcripts, so treat the forwarded one as semi-exposed and give it its own low spending cap in the OpenRouter console — caps are per key, which is exactly what makes the split work:

| Key | Cap | Where it lives |
|-----|-----|----------------|
| `openrouter-dev` | low (a few euro) | 1Password → forwarded by `--openrouter` |
| `openrouter-worker` | production | Cloudflare Worker secret (`wrangler secret put OPENROUTER_API_KEY`), copy kept in 1Password |

If the dev key leaks it costs its cap and one rotation. One shared key instead means a leak in any sandbox forces a production rotation *and* a redeploy. Keep the production copy in 1Password regardless: **Worker secrets are write-only** — `wrangler` can set and overwrite them but never read one back, so there is no other record of the value.

The `/api/v1/key` endpoint above is also the cheapest way to confirm a cap actually saved: it returns `limit` and `limit_remaining` for the calling key. A cap that silently did not apply is the failure that only surfaces as a bill.

### SonarCloud (`--sonar`)

SonarCloud authenticates its Web API with a bearer token read straight from `SONAR_TOKEN`, so `--sonar` is the entire chain: 1Password holds the token, `run.sh` reads it on the host at launch, the container gets the current value. Nothing sits in between — no MCP entry, no config file, no CLI login (`sonar-scanner` takes the token as an env var or a CLI argument and writes nothing to disk, so unlike `--gh` there is no on-disk fallback to deliberately leave out).

```bash
# ~/.config/claude-docker/env
CLAUDE_DOCKER_SONAR_OP_REF="op://claude-docker/SonarCloud Token/credential"
```

```bash
claude-docker --sonar ~/repo
# in-container — status only, never the token itself
curl -s -o /dev/null -w '%{http_code}
' -H "Authorization: Bearer $SONAR_TOKEN"   'https://sonarcloud.io/api/qualitygates/project_status?projectKey=<key>'
```

**Mint a user token** (<https://sonarcloud.io/account/security>), **not a project analysis token.** An analysis token is bound to the single project it was created for and answers `404 Project doesn't exist` for any other one. SonarCloud gives an unauthorized caller that *same* 404 for a private project, because it will not confirm one exists. So the wrong token type, an expired token and a genuinely absent project are indistinguishable from the response alone — and all three read as "the project isn't there" rather than as an auth failure. When a project you know exists returns 404, suspect the credential before the project key.

The flip side of that scoping is blast radius: a user token carries its minting account's permissions across the whole organisation, and there is no narrower scope than "that user". Mint it from an account whose SonarCloud visibility matches what the container should be able to see, give it an expiry, and rotate it in 1Password — the next launch picks the new value up with no in-container edit.

### myEntryPoint test Postgres (`--mepdb`)

The myEntryPoint test suite reads its database from `POSTGRES_TEST_URL`, so `--mepdb` is the entire chain — 1Password holds the DSN, `run.sh` resolves it on the host at launch, and the container receives the current value every session. Nothing sits in between and nothing is written to disk inside the container, so a rotation in 1Password lands on the next launch with no in-container edit.

```bash
claude-docker --claude-auth --aws --glab --mepdb ~/dev/myEntryPoint
psql "$POSTGRES_TEST_URL" -c 'select 1'   # in-container
```

This flag, `--rr-e2e` and `--hetzner-infra` are the three whose op-refs are **defaulted** rather than configured. The others name a class of service (*a* GitLab, *a* Cloudflare account) and so have to ask which one; `--mepdb` names a single database, and an env var the user must set to exactly one value is ceremony, not configuration. Override it the same way as the others when you need to:

```bash
# ~/.config/claude-docker/env
CLAUDE_DOCKER_MEPDB_OP_REF="op://claude-docker/brain-test-postgres/dsn"   # the default
CLAUDE_DOCKER_MEPDB_OP_REF=""                                            # 1P path off
```

**A DSN is not a token.** The other credential flags forward something revocable and scopable: narrow a GitLab PAT, give a Cloudflare token an expiry, and the blast radius shrinks. A connection string embeds the password and grants whatever the role grants, for as long as the role exists — there is no scope field to tighten. The mitigation is therefore on the database side, not the flag's: keep the 1Password item pointed at a disposable test instance whose contents the suite is free to truncate, give that role rights on the test database only, and never let the item hold a DSN into anything with real data. Under `--yolo` a prompt-injected workspace file can read the variable, so treat the test database as already compromised and keep it worth nothing.

**MEP's test instance.** The default item points at a dedicated, disposable container, `myentrypoint-test-postgres`, defined in myEntryPoint's `compose.test.yml` (tmpfs data, published on `127.0.0.1:47304`; boxes reach it at `host.docker.internal:47304`). `cd-mep` brings it up (`op run --env-file=compose.test.env -- docker compose -f compose.test.yml up -d --wait`) before every launch. Unlike `cd-brain`, a failure only prints `MEP test database unavailable: <compose error>` and launches anyway, so a box for work that needs no database still starts.

**Brain (`--braindb`).** laslo/brain's suite gets the same treatment under its own variable, `BRAIN_TEST_DSN`, from `op://claude-docker/laslo-brain-test-postgres/dsn` by default (`CLAUDE_DOCKER_BRAINDB_OP_REF` to override, `""` to switch off). It points at a dedicated, disposable container, `brain-test-postgres`, defined in laslo/brain's `compose.test.yml` and published on `127.0.0.1:47401` for host-side tests. Boxes don't use that port: `--braindb` attaches the box to the network the running container is on (read with `docker inspect`, so the compose project name isn't hardcoded) and rewrites the in-box `BRAIN_TEST_DSN` to `brain-test-postgres:5432`. Docker Desktop's `host.docker.internal` forward dropped connects under the suite's load (11-60 s stalls, then an asyncpg `TimeoutError`). The launch aborts if the container isn't running, sits on more than one network, or `--host-net` / `CLAUDE_DOCKER_NETWORK` already picked a network. While a box is attached, `docker compose down` on `compose.test.yml` can't remove the network; stop the box first. It is deliberately separate from MEP's. `cd-brain` bakes the flag in and brings the container up (`op run --env-file=.env.test -- docker compose -f compose.test.yml up -d --wait`) before every launch. Docker Desktop doesn't fail `up` when 47401 is already taken (the container comes up healthy with the port unpublished), so `cd-brain` checks `docker port`, recreates the container once if the port is missing, and aborts the launch if it still is.

### RingRecipe live E2Es (`--rr-e2e`)

RingRecipe's live-backend E2Es sign in as two fixed test accounts, and `Flutter/tool/e2e.sh` reads all six values it needs **from the environment with no file fallback** — the project's goal is no test password on disk. `--rr-e2e` is what makes that reachable: the suites run *inside* the container, which has neither `op` nor any 1Password identity, so the host resolves the passwords at launch and they then exist only in the container's process environment.

```bash
claude-docker --claude-auth --supabase --rr-e2e ~/dev/ringrecipe
tool/e2e.sh live      # in-container, from the Flutter/ directory
```

Both op-refs are **defaulted**, for the same reason `--mepdb`'s is — the flag names one project's two fixed accounts, not a class of service — so the flag alone is the whole setup for that half. The connection pair has no 1Password path at all and belongs in the env file:

```bash
# ~/.config/claude-docker/env
SUPABASE_URL=https://<ref>.supabase.co
SUPABASE_ANON_KEY=<publishable-or-anon-key>
# Defaulted in run.sh; set only to override, or to "" to switch an account off.
CLAUDE_DOCKER_RR_E2E_OP_ITEM="op://claude-docker/RingRecipe e2e account"
CLAUDE_DOCKER_RR_E2E2_OP_ITEM="op://claude-docker/RingRecipe e2e2 account"
```

**The refs name an item, not a field.** Every other flag's `*_OP_REF` points at one field; these point one level up, because username and password are both read from each login item — the account emails are not secret, but the item already holds them and one source per account beats two. The `_OP_ITEM` suffix marks that difference in shape, so a `"$ref/password"` in `run.sh` reads as intended rather than as a typo.

**Keep it out of `--supabase`.** Both flags concern the same Supabase project, which makes merging them tempting, and they are not the same credential: `--supabase` forwards an **account-wide** Management-API PAT for the MCP server, while these are two end-user logins to one project with no admin rights at all. Folding them together would hand every session that only wants to run a test suite a token that can reach every project on the account.

**Off-disk, not out-of-memory.** `e2e.sh` passes these on as `--dart-define` arguments, so at runtime they sit in the test process's argv and are compiled into the test bundle; a forwarded env var is also visible via `docker inspect` to anyone who can reach the daemon. That is the same exposure the `--supabase` PAT already has. What this flag buys is that no password is written to the bind mount — not that the value is unreadable once a session is running.

**Failures name themselves.** The 1Password preflight aborts the launch when a read is needed and the service-account token is dead, a flag whose credential fails to resolve aborts before `docker run` (see [A flag that resolves to nothing aborts the launch](#a-flag-that-resolves-to-nothing-aborts-the-launch)), and `e2e.sh` lists the variables it is missing and exits 1. A forgotten flag therefore reports a missing variable rather than surfacing later as a Supabase authentication error that blames the wrong thing.

### Hetzner Cloud infrastructure (`--hetzner-infra`)

myEntryPoint runs on a Hetzner VM. Sessions need an API token only to change infrastructure (create the server, change its firewall, run a restore drill), never for day-to-day work, so the flag is off everywhere and no launcher bakes it in:

```bash
cd-mep --yolo --hetzner-infra
echo "len=${#HCLOUD_TOKEN}"   # in-container; > 0 with the flag, 0 without
```

**Two vaults, one launch.** The `claude-docker` vault holds only secrets that are cheap to rotate and reach disposable resources. A Read & Write Hetzner token is neither: it can delete the live server along with its backups. It therefore lives in its own vault, `claude-docker-infra`, which only a second, read-only service account can see. `run.sh` reads that one ref with the second account and everything else (`--gh`, `--mepdb`, …) with the everyday one. A leaked everyday token cannot reach the Hetzner token.

One-time setup on the host (WSL):

1. 1Password: create vault `claude-docker-infra`, store the token as item `hcloud-mep`, field `token`.
2. 1Password → Developer → Service Accounts: create one with **read** on `claude-docker-infra` only.
3. Paste its token into `~/.config/op/infra-service-account-token` and `chmod 600` it. That is a pointer file, the same split as the everyday token, and no rc edit is needed.

```bash
# ~/.config/claude-docker/env — all defaulted; set only to override
CLAUDE_DOCKER_HETZNER_OP_REF="op://claude-docker-infra/hcloud-mep/token"
CLAUDE_DOCKER_HETZNER_OP_TOKEN_FILE=/home/<you>/.config/op/infra-service-account-token  # absolute: this file is not shell-expanded
```

**Failures abort.** A missing token file, a revoked infra account or a missing item each stop the launch before `docker run`, naming the ref, and a 403 from the read points at the infra token file rather than the everyday account. A dead *everyday* token does not block an infra-only launch, because the infra read does not depend on it.

### AWS SSO flow (`--aws`)

Standard SSO usage works unchanged: `aws sso login --profile X && export AWS_PROFILE=X` on the host, then `claude-docker --aws`. The container reads the short-lived SSO bearer token from `~/.aws/sso/cache` via the read-only mount.

If you'd rather not mount `sso/cache` either, flatten to env vars after login:

```bash
aws sso login --profile X
eval "$(aws configure export-credentials --profile X --format env)"
claude-docker --aws ...
```

The exported temp creds are picked up as static keys and materialized into a named profile inside the container (not ambient env). By default that profile is `aegon`, so select it with `--profile aegon` in-container; set `CLAUDE_DOCKER_AWS_STATIC_PROFILE` to a fitting name if the exported creds aren't Aegon's. The SSO cache is not needed inside; temp creds freeze at container start (~1h TTL).

### Static keys via 1Password (`--aws`)

When the host has no `~/.aws/` config — or you'd rather keep static IAM-user keys out of `~/.aws/credentials` and host env vars — store them in 1Password and point at the item:

```bash
# 1P item op://claude-docker/aegon-aws with custom fields:
#   access_key_id, secret_access_key, region   (session_token optional)

export CLAUDE_DOCKER_AWS_OP_REF="op://claude-docker/aegon-aws"
claude-docker --aws ~/repo
```

`run.sh` calls `op read` for each canonical sub-field (`access_key_id` / `secret_access_key` required, `session_token` / `region` optional) and hands them to the container under `CLAUDE_DOCKER_AWS_STATIC_*` transport vars; `entrypoint.sh` writes them into `~/.aws/credentials` under the profile named by `CLAUDE_DOCKER_AWS_STATIC_PROFILE` (default `aegon`), then unsets the transport vars. Required field missing → silent no-op; host `AWS_ACCESS_KEY_ID` takes precedence over the OP ref when both are set. Rotation point becomes the 1P item; no host file ever holds the secret, and the in-container credentials file is discarded on `--rm` exit. Use it in-container with `--profile aegon` alongside your mounted SSO profiles.

### Git-host tokens via 1Password (`--gh` / `--glab` / `--ado`)

To make 1Password the single source of truth for every git-host PAT — no tokens in `~/.config/gh/hosts.yml`, `glab-cli/config.yml`, host env, or dotfiles — store each PAT in a 1P item and point the matching `*_OP_REF` at it:

```bash
export CLAUDE_DOCKER_GITHUB_OP_REF="op://claude-docker/github-pat/credential"
export CLAUDE_DOCKER_GITLAB_OP_REF="op://claude-docker/gitlab-pat/credential"
export CLAUDE_DOCKER_ADO_OP_REF="op://claude-docker/AzureDevOps PAT/credential"
claude-docker --gh --glab --ado ~/repo
```

**Persist the refs in a file, not your shell rc (recommended).** An `export` in `~/.bashrc` is re-read only by *new* interactive shells, so a long-lived, reused console launches `claude-docker` with the *old* environment — a ref you added later is silently empty, and the container gets no credential with no error. Put the refs in `~/.config/claude-docker/env` instead (override the path with `CLAUDE_DOCKER_ENV_FILE`; respects `XDG_CONFIG_HOME`), which `run.sh` reads at launch regardless of shell-startup timing:

```bash
# ~/.config/claude-docker/env — one KEY=value per line; `export ` and quotes optional
CLAUDE_DOCKER_GITHUB_OP_REF="op://claude-docker/github-pat/credential"
CLAUDE_DOCKER_GITLAB_OP_REF="op://claude-docker/gitlab-pat/credential"
CLAUDE_DOCKER_ADO_OP_REF="op://claude-docker/AzureDevOps PAT/credential"
```

Values are read literally (no shell expansion, `#`-first lines are comments — but **not** trailing ones: `FOO=bar  # note` puts `bar  # note` in the value, so keep notes on their own line) and an already-set env var wins, so a one-off `export … ; claude-docker …` still overrides the file. The op:// values are pointers, not secrets, so the file is safe on disk — the PATs stay in 1Password.

For each opted-in flag, when the host env var (`GH_TOKEN`/`GITHUB_TOKEN`, `GITLAB_TOKEN`, `AZURE_DEVOPS_EXT_PAT`) is unset, `run.sh` runs `op read` on the host and forwards the resulting token into the container. **For `--gh`, setting the op-ref is authoritative — the `gh auth token` CLI fallback is skipped when the ref is present, so a stray host login can't shadow the 1Password value** (this is what prevents the "multiple logins" drift). **`--glab` goes further: it has no on-disk fallback at all** (no config mount, no config parse) — GitLab auth comes only from `GITLAB_TOKEN` (host env or op-ref), so there's nothing to shadow it. Host env vars still win over the op-ref when both are set (an explicit override / escape hatch). ADO's PAT has no CLI tool storing it on disk, so its only sources are the env var and the op-ref.

Least-privilege pays off here since the resolved token is visible in the container env: scope the GitHub PAT (fine-grained, only the repos you touch), give the GitLab PAT just `api` + `write_repository` (classic scopes), and set expiries. Rotation point becomes the 1P item. To retire the old on-disk logins so 1Password is the only source, run `gh auth logout` / `glab auth logout` on the host and remove any lingering `GH_TOKEN`/`GITLAB_TOKEN` exports from your shell profile. On a bad-VPN day `op read` can time out (capped by `CLAUDE_DOCKER_OP_TIMEOUT`, default 15s) — that read is then abandoned rather than hanging startup, and the launch aborts before `docker run` rather than starting a container quietly missing the credential.

#### Named ADO profiles (a second Azure DevOps org)

`--ado` defaults to one org and one PAT, the SBP one. A box for another org,
such as a customer's own Azure DevOps, uses a named profile set by its
launcher, so that box never holds the SBP PAT:

```bash
# in the launcher (cd-apg)
export CLAUDE_DOCKER_ADO_PROFILE=apg
export CLAUDE_DOCKER_ADO_APG_OP_REF="op://claude-docker/AzureDevOps PAT APG/credential"
export CLAUDE_DOCKER_ADO_APG_ORGS=aamnld          # comma list
exec "$CD_RUN" --ado "$ws" "$@"
```

- **PAT:** only from `CLAUDE_DOCKER_ADO_<NAME>_OP_REF`, forwarded as `AZURE_DEVOPS_EXT_PAT`. A host `AZURE_DEVOPS_EXT_PAT`, `CLAUDE_DOCKER_ADO_OP_REF` and `CLAUDE_DOCKER_ADO_ORG` are ignored.
- **git:** the credential helper answers only for `https://dev.azure.com/<org>/…` for the profile's orgs. Matching is case-sensitive, so spell each org as it appears in ADO's own clone URL.
- **Fails closed, with no escape hatch:**
  - a missing op-ref, a failed read, or an empty or invalid org list aborts the launch;
  - `CLAUDE_DOCKER_OP_OPTIONAL=1` does not apply;
  - `--ado-admin` is refused.
- **Launcher only:** `CLAUDE_DOCKER_ADO_PROFILE` is ignored in the env file, so the file can never turn cd-ct into a profile box.
- **Label for the default box:** `CLAUDE_DOCKER_ADO_LABEL=<label>` (launcher only, like the profile) changes a default box's tag to `ado:<label>` and nothing else. cd-ct and cd-ws13 set `ct`. A profile box ignores it.
- **Probe:** one request per org, with each warning naming `--ado@<org>` when there are several orgs.
- **Masking:** the box never sees the persisted `az devops` login and defaults, which belong to the default box.

**Placing a profile PAT.** You do this yourself; no box handles it.

1. Create the PAT in that org (user settings, Personal access tokens). Set Organization to that org only and the scope to the minimum, e.g. Code → Read.
2. Store it in 1Password at the item and field the launcher's op-ref names, e.g. vault `claude-docker`, item `AzureDevOps PAT APG`, field `credential`.
3. Check it is readable without printing it: `op read "<ref>" | wc -c`.
4. Relaunch the box.

#### Named GitHub profiles (a box that must not hold your own token)

`--gh` defaults to one token, normally your personal one. A box that works on
someone else's repos, such as `cd-inat` on `schubergphilis/inat`, uses a named
profile set by its launcher, so that box never holds the personal token:

```bash
# in the launcher (cd-inat)
export CLAUDE_DOCKER_GITHUB_PROFILE=inat
export CLAUDE_DOCKER_GITHUB_INAT_OP_REF="op://claude-docker/inat-github-ro/credential"
exec "$CD_RUN" --gh "$ws" "$@"
```

- **Token:** only from `CLAUDE_DOCKER_GITHUB_<NAME>_OP_REF`, forwarded as `GH_TOKEN`. A host `GH_TOKEN` or `GITHUB_TOKEN` (shell or env file), `CLAUDE_DOCKER_GITHUB_OP_REF` and the host `gh` login are ignored.
- **git:** the credential helper is set up for `github.com` only, whatever the host's gh config lists.
- **Masking:** the box never sees the `gh` login persisted on `claude-code-root`, which belongs to the default `--gh` boxes.
- **Fails closed, with no escape hatch:** a missing op-ref or a failed read aborts the launch; `CLAUDE_DOCKER_OP_OPTIONAL=1` does not apply.
- **Launcher only:** `CLAUDE_DOCKER_GITHUB_PROFILE` is ignored in the env file. The profile's own op-ref may sit there, overriding the launcher's default.

Placing the token works as for an ADO profile: a fine-grained PAT scoped to the repos the box needs, stored at the item and field the op-ref names.

#### A flag that resolves to nothing aborts the launch

An opt-in flag is a promise that the credential will be in the container. `run.sh` checks that promise twice, both times before `docker run`:

- every `op read` that failed is collected and listed back by ref;
- every active credential flag is then re-checked against the variable it was supposed to fill — which also catches a flag whose `*_OP_REF` is set to `""` with no host env var behind it, a case no read failure would report.

Either check aborts the launch, naming the flags and refs involved. A missing `op` binary while a flag needs it aborts as well, instead of letting every credential block skip in silence. `--aws` and `--tfe`/`--tofu` are exempt from the second check: both also carry credentials by read-only mount (`~/.aws/config` + `~/.aws/sso`, `~/.terraform.d/credentials.tfrc.json`), so an empty env var there is the normal SSO / on-disk-token case rather than a failure.

This is deliberately harsher than a warning. Warnings go to stderr and Claude Code repaints the terminal the moment the container starts, so the only remaining evidence is the credential's absence — and a test suite that *skips* its database tests looks exactly like one that passed. That is how a `--mepdb` launch on 2026-09-23 came up with `GH_TOKEN` but no `POSTGRES_TEST_URL`, leaving 329 Postgres-gated myEntryPoint tests unexecuted and reported as skips.

A single failed read is usually a transient `op read` timeout: re-run, or raise `CLAUDE_DOCKER_OP_TIMEOUT`. To launch without the credentials anyway, set `CLAUDE_DOCKER_OP_OPTIONAL=1` — the same escape hatch the 1Password preflight offers.

#### A rejected token warns at launch

A token that is present but expired or revoked passes the check above. So after it, `run.sh` makes one identity request per credential flag (`api.github.com/user`, GitLab `api/v4/user`, ADO `connectionData`, Jira `myself`, and so on). A rejected token prints `claude-docker: --<flag> token rejected (HTTP 401) - rotate it on the host before relying on this box` and the launch continues. Claude Code repaints the terminal a moment later, so the rejected flags also go into the container as `CLAUDE_DOCKER_REJECTED_TOKENS`, and the statusline shows a red `token-dead:<flags>` tag after the `docker:` one, on the second line, for the whole session. A network error, timeout, 5xx or a 403 prints nothing; 403 only counts for Cloudflare, which uses it for bad tokens. The requests run in parallel and give up after 2 s, and each token reaches `curl` on stdin, never in argv. `CLAUDE_DOCKER_NO_TOKEN_PROBE=1` turns the check off.

Not checked: `--aws`, `--tofu`, `--mepdb`, `--braindb`, `--brain`, `--brain-notion`, `--rr-e2e`, `--tfe` when its token is only in the mounted credentials file, and `--ado`/`--ado-admin` without `CLAUDE_DOCKER_ADO_ORG`. ADO has no org-less endpoint that accepts an org-scoped PAT.

#### GitLab fine-grained PAT recipe (self-managed instances)

Newer self-managed GitLab (e.g. `sbp.gitlab.schubergphilis.com`) offers **fine-grained** PATs that scope by resource + permission instead of the classic `api`/`write_repository` scopes. Both `git` (clone/pull/push) and `glab` read the token from `GITLAB_TOKEN`, so one fine-grained token covers both. Mint it on the *correct instance* (check the URL bar is the self-managed host, not `gitlab.com`), then store the value at `op://claude-docker/gitlab-pat/credential`.

A working scope set (git pull/push + `glab mr`/tag/work-item flows across all your repos):

- **Group and project access:** *All groups and projects that I'm a member of, including future ones* (simplest; or pick specific groups like `sbp-ai`, `ASR`, `aegon`).
- **Repository:**
  - `Code`: Download, Push, Read — **the git-critical one**; clone/pull/push won't work without it.
  - `Repository`: Read, Update
  - `Branch`: Create, Delete, Read, Protect
  - `Commit`: Read, Create
  - `Merge Request`: Create, Approve, Merge, Update, Read
  - `Repository Tag`: Create, Read — needed for release-tag flows.
- **Projects:** `Project`: Read
- **Project Planning:** `Work Item`: Create, Delete, Read, Update — for issue/work-item ops via `glab`/API.

Leave the **User** and **Global** permission blocks empty. Absolute minimum for a read-only `git pull` is just `Code` (Read); the rest enable the everyday push/MR/tag/issue workflow so you don't have to re-mint. Note the expiry date GitLab forces (usually ≤1 year) — re-mint into the same 1P item to rotate.

### Python venvs (uv)

`run.sh` sets `UV_PROJECT_ENVIRONMENT=/home/claude/.venvs/<box key>` (the agent-bus key, e.g. `clients.asr.asr-kb`), so `uv sync` / `uv run` build the venv on the `claude-code-root` volume instead of in the repo's `.venv`. The workspace bind of `C:\` is 9p/drvfs, where syncing a package with many files (mkdocs-material, ~13.6k) takes longer than any tool timeout; on `/home/claude` the same sync takes seconds. The key is per box, not per project: a box that mounts several uv projects (`cd-dev`, `cd-asr-ref`) shares one venv, and uv re-syncs it whenever you switch projects. Scripts that call `.venv/bin/...` directly won't find it — use `uv run`. To use the in-tree venv anyway: `UV_PROJECT_ENVIRONMENT=.venv uv sync`.

### .NET and private NuGet feeds

With the `dotnet` feature, `dotnet` is on PATH with SDKs 8, 9 and 10 side by side under `DOTNET_ROOT=/opt/dotnet`, and `dotnet tool install -g` shims land in `~/.dotnet/tools`. `EnableSourceControlManagerQueries=false` is set image-wide so builds work in worktrees made with relative paths (SourceLink's git reader rejects that repo extension); box-built assemblies carry no commit SHA as a result. The package cache stays at its default `~/.nuget/packages`, which lives in the `claude-code-root` named volume, so a restore is paid once per volume rather than once per container.

Nothing extra is needed for public feeds. For a private Azure DevOps Artifacts feed, pair `--ado` (which already puts the PAT in the container as `AZURE_DEVOPS_EXT_PAT`) with a user-level NuGet config that **references the variable instead of storing the token**:

```bash
# inside the container, once per named volume
mkdir -p ~/.nuget/NuGet
cat > ~/.nuget/NuGet/NuGet.Config <<'XML'
<?xml version="1.0" encoding="utf-8"?>
<configuration>
  <packageSourceCredentials>
    <!-- element name must match the <add key="..."> of the source in the repo's nuget.config -->
    <MyFeed>
      <add key="Username" value="pat" />
      <add key="ClearTextPassword" value="%AZURE_DEVOPS_EXT_PAT%" />
    </MyFeed>
  </packageSourceCredentials>
</configuration>
XML
```

NuGet expands `%VAR%` at read time, so no token is written to disk. It has to be the **user-level** config (`~/.nuget/NuGet/NuGet.Config`), not one passed with `--configfile`: `dotnet list package --vulnerable` ignores `--configfile`, so a repo-local credentials file leaves exactly that command unauthenticated.

### Terraform Cloud workflow

Standard usage targets `app.terraform.io` (HCP Terraform). The same flow works for Terraform (`--tfe` + `tfenv`) and OpenTofu (`--tofu` + `tofuenv`):

```bash
# Terraform
terraform login app.terraform.io          # one-time on host
claude-docker --tfe ~/repo
tfenv install                             # reads .terraform-version
terraform plan

# OpenTofu
tofu login app.terraform.io               # one-time on host (writes the same file)
claude-docker --tofu ~/repo
tofuenv install                           # reads .opentofu-version
tofu plan
```

The `terraform` feature (added by `--tfe` or `--tofu`, or named with `--with`) ships `tfenv` and `tofuenv` (pure-bash version managers from the same `tofuutils` community) and **does not** ship a pre-installed `terraform` or `tofu` binary — versions are project-pinned (`required_version` / `.terraform-version` / `.opentofu-version`) and a single bundled version would drift against real workspaces. Both `tfenv install` and `tofuenv install` write binaries under `/opt/<tool>/versions/`, which is **not** in the `claude-code-root` named volume; downloads do not persist across `docker run --rm` exits. `tfenv` and `tofuenv` are not in `claude-code:local`, so a [child image](#extending-the-image) that wants a specific version baked in installs that binary itself. With no default, `terraform` or `tofu` in a module that has no `.terraform-version` / `.opentofu-version` fails with "Version could not be resolved": that is intended, so pin the version in the module (commit the file), or for a one-off run `tfenv install <v> && tfenv use <v>` (`tofuenv` likewise), which lasts until the box exits.

Token alternative: instead of (or in addition to) the credentials file, export `TF_TOKEN_app_terraform_io=<token>` on the host and `--tfe` or `--tofu` will forward it. Both terraform and tofu CLIs honour the env var and the file.

OpenTofu reads its CLI configuration from `~/.tofurc` (distinct from terraform's `~/.terraformrc`). The `--tofu` flag mounts that file read-only if the host has one — useful when a project relies on a custom provider mirror, `plugin_cache_dir`, or `dev_overrides` block defined in `~/.tofurc`. The credentials file path is shared between the two ecosystems, so `--tfe` and `--tofu` compose freely: pass both when working in a mixed-IaC repo.

### Private git module fetch

`--gh` and `--glab` don't just authenticate the matching CLI tool — they also teach in-container `git` how to clone private HTTPS repos against the same hosts. At container startup, a small entrypoint script reads the forwarded `GH_TOKEN` / `GITLAB_TOKEN` and configures a per-host git **credential helper**:

```bash
git config --system credential.https://$HOST.username oauth2
git config --system credential.https://$HOST.helper \
  '!f() { test "$1" = get && printf "password=%s\n" "$GITLAB_TOKEN"; }; f'
```

for every GitHub host enumerated from your host's `~/.config/gh/hosts.yml` and every GitLab host in `CLAUDE_DOCKER_GITLAB_HOSTS` (or the canonical public host when the list is empty). The helper reads the token from the forwarded env var **at auth time**, so the secret is supplied during the HTTPS handshake — it is never embedded in a URL. After that, anything that shells out to git — `tofu init` / `terraform init` pulling private modules, `go get` against a private VCS, plain `git clone` — works without prompting.

```bash
claude-docker --glab ~/my-iac-repo
# inside the container:
tofu init                    # private GitLab module sources Just Work
git clone https://sbp.gitlab.schubergphilis.com/<group>/<repo>.git
```

**No token in git output.** Because there is no `url.<host>.insteadOf` rewrite, every URL-printing git command (`git remote -v`, `git fetch -v`, `git ls-remote`, `git remote prune`, clone/push progress) shows the **bare** `https://<host>/...` URL. The token never appears in git output, so it can't leak into a log, shell history, or AI-agent transcript that captures that output. (The earlier `insteadOf` approach embedded `oauth2:$TOKEN@host` in the URL, which git echoed into all of those.)

**Ephemerality.** The helper config is written to `/tmp/claude-docker-gitconfig`, which `/etc/gitconfig` includes (the box user can't write `/etc/gitconfig` itself). It lives in the container's writable layer and is discarded on `docker run --rm` exit. The config holds only a *reference* to the env var (`$GITLAB_TOKEN`), not its value, so the token isn't written to disk at all — and nothing persists across container exits via the `claude-code-root` named volume (which only mounts `/home/claude/`, not `/tmp/`). A `git config --system --list` shows the `$GITLAB_TOKEN` text in the helper, not the secret.

**User overrides win.** Git precedence is `--local > --global > --system`. If you maintain a custom `~/.gitconfig` inside the container (persisted via `claude-code-root`) with your own credential or `url.<host>.insteadOf` rules, they override the system-level default — your intent wins. Debug with `git config --show-origin --get-all credential.https://<host>.helper`.

**HTTPS only.** The helper applies to `https://<host>/...` URLs. SSH remotes (`git@<host>:...`) are unchanged and would need separate SSH-agent / key forwarding (not built in — wider threat surface than HTTPS tokens).

**Scope.** Today wired up for `--gh`, `--glab`, and `--ado` (default host `dev.azure.com`; override via `CLAUDE_DOCKER_ADO_HOSTS=<csv>` to add legacy `*.visualstudio.com` hosts or self-hosted Azure DevOps Server; a named ADO profile narrows it to `dev.azure.com/<org>` per profile org and ignores `CLAUDE_DOCKER_ADO_HOSTS`). `--tfe` / `--tofu` don't get the treatment because terraform/tofu fetch modules over git (which `--gh`/`--glab`/`--ado` covers) rather than over the HCP Terraform API; their tokens are for `app.terraform.io`, not for code hosts. If you need a different forge (Bitbucket, Gitea, etc.), it would need its own credential flag.

## Threat model

The container narrows blast radius vs. running `claude --yolo` on the host, but it is **not** a full sandbox:

- **Protected:** host filesystem outside your passed workspaces, host `~/.aws/credentials` (long-lived keys), host AWS config dir is read-only from inside (container can't persist changes back); no host glab-cli config is mounted at all, and `/home/claude/.config/glab-cli` is always tmpfs-masked. When a broad mount sweeps this launcher's own directory into a workspace (e.g. all of `C:\dev` pulls it in under `tools/`), that one directory is overlaid read-only by default (kernel-enforced — the box can't write through it), so a `--yolo` container can't rewrite the host launcher or its shipped hooks and have them run on the next start. Only the launcher dir is pinned — the rest of the workspace, including everything else under `tools/`, stays writable. `--tools` opts the launcher dir back into read-write.
- **Exposed:** your passed workspaces are read-write (except this launcher's own directory when swept in, read-only unless `--tools` — see Protected above); short-lived AWS SSO bearer tokens (`~/.aws/sso/cache`) are readable inside the container; `gh`/`GITLAB_TOKEN`/`AZURE_DEVOPS_EXT_PAT`/`AZURE_DEVOPS_ADMIN_PAT`/`JIRA_API_TOKEN`/`SUPABASE_ACCESS_TOKEN`/`CLOUDFLARE_API_TOKEN`/`OPENROUTER_API_KEY`/`SONAR_TOKEN`/`POSTGRES_TEST_URL` env vars are readable, each only under its own flag (`POSTGRES_TEST_URL` is a DSN, so it carries a database password rather than a revocable token — see [myEntryPoint test Postgres](#myentrypoint-test-postgres---mepdb)); under `--hetzner-infra` `HCLOUD_TOKEN` is readable, and it can delete the myEntryPoint server and its backups (see [Hetzner Cloud infrastructure](#hetzner-cloud-infrastructure---hetzner-infra)); under `--rr-e2e` the two RingRecipe test-account passwords (`E2E_PASSWORD`/`E2E2_PASSWORD`) are readable too, and reach the test process argv as `--dart-define` values — the flag keeps them off disk, not out of memory (see [RingRecipe live E2Es](#ringrecipe-live-e2es---rr-e2e)); under `--gh`/`--glab`/`--ado` the matching token is also reachable by in-container `git` via a per-host credential helper (system config, included from `/etc/gitconfig`) that reads the env var at auth time (same blast radius as the env var; unlike the prior `insteadOf` approach the secret is NOT written to any git config file and does NOT appear in git URL output — see [Private git module fetch](#private-git-module-fetch)); `--jira` only forwards as env vars (no git config write); full outbound network. Under `--host-net` the container also shares the host network namespace, so it can reach host localhost and LAN services.
- **Runtime code-fetch:** the primitives below fetch and execute code from public sources on first use, and under `--yolo` a prompt-injected workspace can trigger them. A box has the base's plus those of the [features](#features) it holds, so naming fewer features narrows this list.
  - **Base:** `npx` and `pnpm dlx` (npm), `uvx` (PyPI). `pnpm dlx` adds zero marginal blast radius vs the already-reachable `npx`; `uvx` is a PyPI execution primitive.
  - **`go`:** `go install` and `go run <module>@<version>` (the Go module proxy), and Go toolchain auto-download from `go.dev` for a toolchain a workspace's `go.mod` `toolchain` line selects (`GOTOOLCHAIN=auto`, the default).
  - **`terraform`:** `tfenv install` (`releases.hashicorp.com`) and `tofuenv install` (`github.com/opentofu/opentofu/releases`), whose downloaded `terraform`/`tofu` binaries are intentionally **not** sha256-pinned in the image (versions are project-pinned via `.terraform-version`/`.opentofu-version`, so the image stays neutral on version policy).
  - **`dotnet`** (and `sql`, which requires it): `dotnet tool install` and NuGet restore (nuget.org or a configured feed). **`android`:** a project's Gradle wrapper downloads the Gradle version it names, plus plugins and dependencies. **`flutter`:** `flutter pub get` (pub.dev), and the engine re-fetch for `flutter build apk`. **`azure`:** `az extension add`. `aws`, `chrome` and `playwright` add none (use the bundled Chrome, not `playwright install`).

  Build-time installs are pinned by version + sha256 (sha512 for .NET) where the ecosystem supports it: in the base the claude-code native binary, the uv binary and the glab .deb; in features the AWS CLI, tfenv and tofuenv source archives, the Go toolchain, the .NET SDKs, the Flutter tarball (x86_64; aarch64 clones the tag), Chrome for Testing and chromedriver, Gradle, the Android cmdline-tools, go-sqlcmd, the sqlpackage `.nupkg`, and Playwright's requirements (hash-locked). openspec and pnpm are pinned by version only (npm) — `--ignore-scripts` blocks lifecycle scripts at install time but does not protect against a compromised registry serving a malicious tarball at the pinned version. `gh`, `azure-cli`, the JDK and the other apt packages come unpinned from their apt repositories. `~/.tofurc` mounted under `--tofu` is host CLI configuration, not credentials; it is read-only inside the container but a prior `--tofu` session can leave a `/home/claude/.tofurc` from `claude-code-root` visible to a later no-flag session (residual config, not a credential leak — use `--ephemeral` for full isolation).
- **Feature recipes:** `features/` sits inside the launcher directory, so the read-only launcher overlay (see Protected) covers it: only a box that can already edit `run.sh` (`--tools`, or a workspace that is the launcher directory or inside it) can change a recipe. A recipe edit takes effect, without review, at the next launch of a box that names the feature; the launch prints the changed feature's name before it builds. The build itself gets no credential, workspace or volume.
- **Implication:** a prompt-injected file in any mounted workspace can exfiltrate those tokens and read/write any workspace. Don't mount repos you don't trust. Rotate tokens if the container is compromised.

### Minimizing credential blast radius

Once resolved, every forwarded PAT is a plain env var in the container (`GH_TOKEN` / `GITLAB_TOKEN` / `AZURE_DEVOPS_EXT_PAT`); the git credential helper in `/etc/gitconfig` holds only a *reference* to that var, not the value. So the residual exposure isn't disk (nothing persists past `--rm`) — it's the env, and the env is total: any code the `--yolo` session runs (a repo's `postinstall`, a test, `go get`, `tofu init` pulling a module, an MCP server) can read the **union of all forwarded tokens at once** and POST them out over the always-open network.

That makes the practical levers:

- **One flag = one credential in the blast radius.** Each `--gh` / `--glab` / `--ado` adds a token to the exposable set. Pass only what the *session* needs: GitLab-only work → `--glab`, not the kitchen sink. A hostile repo in a `--glab`-only session can steal the GitLab token but not GitHub + ADO + AWS. This is the single biggest reduction and it costs nothing but a narrower launch line (alias per work-profile to kill the friction).
- **Scope the PATs least-privilege.** Fine-grained, only the groups/repos you touch, with expiries. Note ADO PATs default org-wide-all-scopes; GitHub fine-grained and self-managed-GitLab fine-grained let you bound to specific repos/groups. A "member of all groups, including future ones" GitLab token is maximally convenient and maximally broad.
- **Mount scoping doubles as blast-radius control.** Mount only the subtree a session needs (e.g. `sbp/cis/`), not your whole dev root — a prompt-injected file can only reach what's mounted.
- **Rotation is a single point.** With every PAT sourced from a 1Password `op://` ref (no on-disk `gh` login, no `*_TOKEN` shell export shadowing it), a compromise is one 1P item to rotate and every future launch picks it up. Shadow sources (a stray `gh auth login`, a profile export) defeat this — host env wins over the op-ref by design, so an exported `GITLAB_TOKEN` silently overrides 1Password.

What flag-minimization does **not** do: shrink exposure *within* a session. Once forwarded, all tokens share one process/env space regardless of source. Only forwarding fewer of them (or scoping them tighter) moves that needle.

Hardening applied: `--cap-drop ALL`, `--security-opt no-new-privileges`, pinned base image + app versions with sha256 verification on downloaded artifacts.

## Git worktrees

Git worktrees embed the path between the worktree and its repo's `.git/` in two link files. By default those paths are absolute, so a worktree created on the host breaks inside the container (and vice versa) because the same files sit at different absolute paths in each environment.

**Recommended (host git ≥ 2.48):** opt in to relative paths once on the host, then worktrees nested inside the repo (e.g. `<repo>/.claude/worktrees/<name>`) round-trip cleanly between host and container — created either side, used from the other — with no repair step.

```bash
# host, one-time per repo (or use --global):
git config worktree.useRelativePaths true

# convert any existing worktree to relative paths:
git worktree repair --relative-paths <worktree-path>
```

After this, `git status` works in both the host and container without further action, including for worktrees created inside the container.

**Fallback — `git worktree repair` (no flag), inside the container:**

```bash
git worktree repair
```

Use this when:

- Your host git is < 2.48 (no `--relative-paths` flag available — `/usr/bin/git` on macOS often lags; Homebrew is usually current).
- You passed a repo and a *sibling* worktree as separate workspace args (`claude-docker ~/repo ~/repo-feature`). Sibling-flattened mounts collapse the parent directory, so the relative offset between worktree and repo is not preserved by the bind mount and relative paths can't help.

**Layout caveat:** relative paths assume the worktree's location relative to the repo's `.git/` is the same in both environments. Nested layouts always satisfy this; moving a worktree to a totally different parent dir breaks both relative and absolute setups.

## Concurrent Claude sessions on one checkout

Nothing enforces one session per checkout. Two sessions in the same repo can't silently overwrite each other's file (Claude Code refuses an Edit to a file changed since it was read), but they do share one working tree, index and branch: one session's `git add -A` / `commit -a` sweeps up the other's half-done edits, and a `checkout` / `stash` / `reset` moves files under it. Give a second session its own worktree at `<repo>/.claude/worktrees/<name>` (see [Git worktrees](#git-worktrees)) — **never in container `/tmp`**, which dies with the container and leaves a dead registration that keeps its branch from being checked out until `git worktree prune`.

A heartbeat-based guard for this (`hooks/worktree-guard.py`) was removed on 2026-10-19 after it had never fired: it cost ~0.35 s per edit, deregistered sessions at every turn end (so an idle session with uncommitted edits was invisible to it), and did not cover host sessions. Recover it from git history (`git log -- claude-docker/hooks/worktree-guard.py`) if concurrent same-checkout sessions become a real problem.

## Session work log (session-worklog)

`hooks/session-worklog.py` records what each session did and warns when a session ends with work left behind. It exists to close a specific failure: finished-but-uncommitted work that survives in the bind-mounted tree but goes *unnoticed* across a context reset, because nothing flags it. Wire it through `settings.docker.json` — [`examples/settings.docker.json`](examples/settings.docker.json) ships the block (`SessionStart` → `start`, `PreToolUse` Edit/Write → `report`, `PostToolUse` Edit/Write → `touch`, `SessionEnd` → `stop`). `start` also reports, so a dirty exit left by the previous session surfaces at session start; repo lookups are cached per directory, so only the first edit in a directory pays for git.

It is **strictly observational**. It reads git state and appends a record; it never commits, pushes, stashes, prunes, cleans, resets, or removes anything.

How it works:

- Repos are discovered by **edit location**, not by the session's working directory. A `PostToolUse` `touch` records the repo of each edited file into a per-session index `/tmp/claude-worklog-<sid>.json`. This is load-bearing: sessions often run from a multi-repo parent like `/workspaces/dev` (which is *not itself a repo*) and edit several subrepos — keying on cwd alone would catch none of them. `SessionStart` and the end cwd are also folded in when they happen to be repos.
- `SessionEnd` appends one NDJSON line per touched repo to `<repo>/.git/claude-sessions/worklog.ndjson` (shared `.git`, so it's visible across containers and never committed): session id, branch, uncommitted/untracked counts, and ahead/behind vs upstream — exactly what the next session's `report` reads, from one `git status` call. Counts only: **no paths, no diff content**, so no secret values are logged.
- On `SessionEnd` it also **warns to stderr**, once per touched repo, when that repo's tree is dirty or has commits not pushed — e.g. `ending in <repo> on 'main' with 3 uncommitted + 1 untracked file(s); 2 commit(s) not pushed`.

Scope and deliberate omissions:

- The log line is written on `SessionEnd` only, **not** per turn — you get one record per real session, per repo it touched.
- Only repos the session actually *edited* (via Edit/Write/MultiEdit/NotebookEdit) or sat in at start/end are tracked. A repo changed only through a `Bash`-driven `git`/editor command, in a directory the session never cd'd into, is not seen.
- No `git fsck` / dangling-commit scan: too slow to run on a 9p bind mount, and that clutter auto-expires. The high-value, low-cost signals are an uncommitted tree and unpushed commits.

## Pasting images

`Cmd-V` to paste a clipboard image doesn't work inside the container — Claude Code reads the macOS clipboard via OS APIs that a Linux container can't reach. Workaround: save the image into any workspace you mounted (e.g. `Cmd-Shift-4` to Desktop, then move it into `~/repo`) and reference it from Claude with `@screenshot.png`.

## Split-pane agent teams

Claude's teammate feature needs tmux. Two modes:

| Flag       | Env var equivalent       | Effect |
|------------|--------------------------|--------|
| *(none — default)* | *(unset)*        | No tmux. Teammates fall back to Claude's **in-process** mode; cycle with Shift+Down. |
| `--tmux`   | `CLAUDE_DOCKER_TMUX=1`   | Plain tmux. Teammates = tmux splits in one terminal tab; switch with `C-b` + arrow keys. Any terminal. |
| `--iterm`  | `CLAUDE_DOCKER_TMUX=cc`  | `tmux -CC` (iTerm2 control mode). Teammates = **native iTerm2 panes/tabs**. macOS + iTerm2 only. |

The env vars are handy for `export` in your shell rc; the flags are handy for one-offs. Both modes need `teammateMode` set in `settings.docker.json` — see [`examples/settings.docker.json`](examples/settings.docker.json). The image already bakes in `CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS=1`, so you don't need to add that env var yourself.

### iTerm2 tips for `cc` mode

- Launch from a tab that is **not** already inside a host `tmux -CC` session — nesting degrades the inner server to plain splits.
- iTerm2 → Settings → General → tmux → Attaching → **"When attaching, restore windows as:"** → `Tabs in the attaching window` keeps the gateway and Claude's content inside one iTerm2 window (default is `Native windows`, which spawns a separate window).
- iTerm2 → Settings → General → tmux → **"Automatically bury the tmux client session after connecting"** → hides the `** tmux mode started **` gateway tab on attach so only the Claude tab is visible. Retrieve the gateway later via Session → Buried Sessions if needed.
- The UTF-8 warning from earlier builds is resolved — the image sets `LANG=C.UTF-8` and `run.sh` passes `tmux -u`.

## Extending the image

A tool more than one box will use belongs in the catalog as a [feature](#features). When a project needs extra tooling (language runtimes, package managers, project-scoped CLIs) that only it will ever use, build a child image and reuse this wrapper via the `CLAUDE_DOCKER_IMAGE` env var — no need to fork `run.sh`.

In the child repo:

```dockerfile
# .claude-docker/Dockerfile
FROM claude-code:local
USER root          # the base ends as the box user (1000:1000)
RUN ...            # add your extras here
USER 1000:1000     # hand back, or the box runs as root
```

```bash
#!/usr/bin/env bash
# claude-docker (project-root entrypoint)
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
IMAGE="claude-code-myproject:local"
docker build -t "$IMAGE" "$here/.claude-docker"
CLAUDE_DOCKER_IMAGE="$IMAGE" exec claude-docker "$@"
```

The child Dockerfile uses `FROM claude-code:local` (locally-built tag) — assumes the base has been built once on the host. Every wrapper flag (`--aws`, `--gh`, `--ephemeral`, `--ro`, `--iterm`, …) keeps working because the child script just exec's into this one with a different image tag. `--with` does too: the features are composed on top of the child image (`claude-docker --with go`, or `--aws`, gives one image holding the child's extras and `go` or `aws`), and `--ephemeral` gets the same composed image as a normal launch. The child image is the base the composed tag hashes, so rebuilding it recomposes at the next launch.

Any extra package managers a child image installs (rustup, ruby, etc.; Go is the `go` feature) *add* to the runtime code-fetch surface noted under [Threat model](#threat-model) — they don't replace the existing `npx`/`pnpm dlx`/`uvx` primitives.

## Troubleshooting

### Box user (uid 1000)

Boxes run as `claude`, uid/gid 1000, with `HOME=/home/claude`. uid 1000 is the WSL login user, so a file a box writes through a `/mnt/c` bind mount shows up as yours in WSL. Until 2026-10 boxes ran as root, and the drvfs `metadata` mount recorded uid 0 / mode 0744 on every file they wrote, which the WSL user could neither run nor edit.

What changed with it, and what didn't:

- **Not widened.** No capability is added back. The old `--cap-add DAC_OVERRIDE`/`FOWNER` are gone, and a non-root process gets no effective capabilities anyway. There is no sudo, no setuid binary and no root-then-drop entrypoint. Mounts are the same set, re-pointed from `/root` to `/home/claude`.
- **Narrowed.** `apt-get install` inside a box no longer works. Bake system packages into the image, or a [child image](#extending-the-image). `npm install -g` lands in `~/.local` (`NPM_CONFIG_PREFIX`), and `uv tool install` still lands in `~/.local`. Both persist in `claude-code-root`.
- **Compatibility.** `/root` in the image is a symlink to `/home/claude`, so absolute `/root/...` paths written by older boxes keep resolving: plugin install paths, venv and tool shebangs, and hook commands in an older `settings.docker.json`. New config should use `$HOME/...` or `~/...`.
- **Writable SDKs.** `/opt/flutter` (`flutter`), `/opt/android-sdk` (`android`), `/opt/tfenv` and `/opt/tofuenv` (`terraform`) are owned by uid 1000, because each tool writes inside its own tree at runtime; a feature recipe gives that ownership with `COPY --chown=1000:1000`, and only to those trees.

### One-off migration from the root-run image

The named volumes and any files that root boxes wrote are still owned by uid 0. A box on the new image refuses to start until `~/.local/bin`, `~/.claude` (and `~/.aws` under `--aws`) are writable. It says so and names this section. Do this once, from WSL, with every box closed:

```bash
# 1. Rebuild the image (from the claude-docker checkout).
docker build -t claude-code:local /mnt/c/dev/tools/claude-shared/claude-docker

# 2. Hand the persisted home to uid 1000. The throwaway container runs as root
#    with Docker's default capabilities (CHOWN included), which is exactly the
#    power boxes do not get. The mkdir pre-creates the mountpoint parents that
#    Docker would otherwise create root-owned on a later --aws/--tfe run.
docker run --rm --user 0:0 --entrypoint sh \
  -v claude-code-root:/r -v claude-code-home:/h claude-code:local \
  -c 'mkdir -p /r/.config/gh /r/.config/glab-cli /r/.aws /r/.terraform.d /r/.local/bin /r/.venvs /r/.inat/rules && chown -R 1000:1000 /r /h'

# 3. Give back the files root boxes left on the host. Only box-written files
#    carry uid 0 in drvfs metadata, so this touches nothing else.
sudo find /mnt/c/dev ~/.claude -xdev -uid 0 -exec chown -h 1000:1000 {} +
```

No sudo password: run step 3 from PowerShell as `wsl -u root -- find /mnt/c/dev /home/aslojvari/.claude -xdev -uid 0 -exec chown -h 1000:1000 '{}' +`. It walks all of `C:\dev` over drvfs, so give it a few minutes.

To list what step 3 would change first: `find /mnt/c/dev ~/.claude -xdev -uid 0 -printf '%h\n' | sort | uniq -c | sort -rn | head`.

## Secret-read guard (deny-secret-reads)

`hooks/deny-secret-reads.py` is a PreToolUse hook on `Bash` (and `PowerShell` on a Windows host) that denies a command whose pipeline would print a credential: a reader (`cat`, `grep -n`, `sed -n`, `head`, `Get-Content`, ...) on a file that holds one in plaintext (shell rc and history, `.env`, `.netrc`, `.pgpass`, the `op/` and claude-docker env files, git/gh/glab/docker/kube credential files, private keys, backups of these), a recursive grep over `~`, or an environment dump (`env`, `printenv`, `echo $GH_TOKEN`, `gci env:`). A pipeline that is already redaction-shaped (`grep -c`, `| sed -E 's/=.*/=<redacted>/'`, `cut -d= -f1`, `${#VAR}`) passes, and the deny reason names those safe forms. Heredoc bodies are ignored, so commit messages and docs that mention these files are not blocked.

It is a guard against carelessness, not a control: `python -c`, `git show` and similar get past it by design. The Read tool is covered separately by `permissions.deny` `Read(//**/...)` rules in the same settings files, which cost nothing per call. Stdlib-only Python, fails open on any internal error; tests in `hooks/test_deny_secret_reads.py` (`cd hooks && python3 test_deny_secret_reads.py`). [`examples/settings.docker.json`](examples/settings.docker.json) shows the wiring.

## Idle auto-handoff (idle-handoff)

**Parked (2026-12-03), not wired.** The owner is trialling Claude Code's built-in idle compaction (`idleCompaction`, on by default; `CLAUDE_CODE_IDLE_COMPACT_MIN_TOKENS=100000` in the example's `env`) for two weeks, and running both would pay twice. The script and its tests stay; the example settings and the host no longer wire its hooks. The statusline still calls `tags` when the script is installed, so a cyan `cold` can still show. To bring it back, restore the four hook entries described below.

`hooks/idle-handoff.py` stops a big session going cold while you are away. The prompt cache lives 1 h, and returning to a 165k-token session after that rewrites the whole cache (about $1.30 on Opus 5.5). A Stop hook with `asyncRewake` waits 55 min after each turn. If nothing has happened by then and the session holds at least 60k tokens of context, it wakes the session once with a fixed prompt ("unattended idle handoff"). That prompt runs the `handoff` skill unattended, which writes `.claude/last-handoff.md` in the project root and stops. While that wake is unanswered, the same script's PreToolUse `Bash` guard denies `git commit` and `git push`.

When you come back, the statusline tag line shows a cyan `cold` (no main-thread response for 60 min) and a green `handoff ready` (the file exists). Run `/clear` yourself. The SessionStart hook (`startup` or `clear`) injects the handoff as context and moves it to `.claude/last-handoff.used.md`. A handoff older than your last prompt in that project goes to `.claude/last-handoff.stale.md` instead, unread. `resume` leaves it alone. The hook adds `/.claude/last-handoff*.md` to the repo's `info/exclude`, so none of these files show in `git status`.

- **What stops a wake:** a prompt, a `/clear` or a new session in the same Claude Code process (the key is the process, as in agent-bus); a wake already fired since your last prompt; a handoff already written since your last prompt; a context below the threshold; or a transcript it can't read.
- **Knobs (env):** `CLAUDE_IDLE_HANDOFF_SECONDS` (3300), `CLAUDE_IDLE_HANDOFF_MIN_TOKENS` (60000), `CLAUDE_IDLE_COLD_SECONDS` (3600), `CLAUDE_IDLE_HANDOFF_PROMPT`, `CLAUDE_IDLE_HANDOFF_STATE` (`~/.claude/idle-handoff`). The Stop hook's `timeout` (3500 in the example) must stay above the wait, because Claude Code kills an `asyncRewake` hook at its timeout.
- **Accepted risk:** Claude Code gives no signal that you are typing, so a wake at minute 55 can land while you are mid-prompt. The turn only writes a file, and your prompt runs after it.
- **Context size** comes from the last main-thread `usage` in the transcript. That format is internal to Claude Code, so if it changes, the estimate reads as unknown and no wake fires.

Wiring, while it was live, was in [`examples/settings.docker.json`](examples/settings.docker.json): `start` on SessionStart, `prompt` on UserPromptSubmit, `guard` on PreToolUse `Bash`, and `stop` on Stop with `"asyncRewake": true`. The box statusline wrapper calls `tags` itself. Stdlib-only Python, fails open; tests in `hooks/test_idle_handoff.py`.

**Host wiring.** The host runs the same script from this checkout. In the host `settings.json`, add the four hooks with `python <checkout>\claude-docker\hooks\idle-handoff.py <start|prompt|guard|stop>`, with the same matchers (`guard` on `Bash|PowerShell` there), `asyncRewake` and timeouts as the example. To get the tags in the host statusline, pipe its stdin JSON to `idle-handoff.py tags` and append what it prints. Without `/proc` (Windows), the key falls back to `session_id`, and a "newest session for this cwd" record makes `/clear` cancel the wait.

## Specs

Current behaviour is in [`../specs/CURRENT.md`](../specs/CURRENT.md); numbered specs live in [`../specs/`](../specs/) and plans in [`../plans/`](../plans/).
