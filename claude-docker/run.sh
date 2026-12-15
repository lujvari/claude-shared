#!/usr/bin/env bash
set -euo pipefail
# Never exit silently (spec 0025): name the line and command set -e stopped on.
# -E carries the trap into functions; the BASH_SUBSHELL guard keeps it quiet
# in $(...) and ( ... ), whose failure the parent either reports or ignores.
set -E
trap '_cd_err_rc=$?; [ "$BASH_SUBSHELL" -ne 0 ] || printf "claude-docker: run.sh line %s: '"'"'%s'"'"' failed (rc=%s)\n" "$LINENO" "$BASH_COMMAND" "$_cd_err_rc" >&2' ERR

# The whole script body sits in one { ...; exit; } group, closed at the bottom
# of the file. bash reads a script incrementally by byte offset, and this one
# blocks in `docker run` for a whole session — so editing run.sh mid-session
# (a git pull, a commit) used to make bash resume at a stale offset in the new
# file on exit and print a bogus syntax error. A group is parsed in full before
# any of it runs, and the `exit` stops bash reading past it. Real syntax errors
# still surface, at launch instead of at exit. The body is left unindented.
{

# Real on-disk directory of this launcher, resolved through any symlinks (the
# ~/bin/claude-docker launcher is typically a symlink into the repo). Used both
# to locate wrapper-shipped assets (e.g. hooks/) that get mounted into every
# container regardless of the user's host ~/.claude config, AND to protect the
# launcher's own directory when a broad workspace mount sweeps it in (see the
# read-only overlay in the workspace loop below). Resolving the symlink is
# load-bearing: a plain `dirname "${BASH_SOURCE[0]}"` yields the symlink's own
# dir (e.g. ~/bin), so the wrapper-asset lookups below would silently find
# nothing and the container would fall back to the host's ~/.claude hooks.
self_src="${BASH_SOURCE[0]}"
while [ -h "$self_src" ]; do
  self_ldir=$(cd -P "$(dirname "$self_src")" && pwd)
  self_link=$(readlink "$self_src")
  case "$self_link" in /*) self_src="$self_link" ;; *) self_src="$self_ldir/$self_link" ;; esac
done
SELF_DIR=$(cd -P "$(dirname "$self_src")" && pwd)

# Override via CLAUDE_DOCKER_IMAGE so child images (FROM claude-code:local) can
# reuse this wrapper's full feature set — credential opt-ins, statusline tag,
# git-identity forwarding, host-config bind-mounts — without forking it.
IMAGE="${CLAUDE_DOCKER_IMAGE:-claude-code:local}"
# The box user. Must match the uid/gid the Dockerfile gives `claude`.
BOX_UID=1000
BOX_GID=1000
TMPFS_USER_OPTS="uid=$BOX_UID,gid=$BOX_GID,mode=0700"

# Keep this in sync with the flag-parsing case statement below — adding or
# removing a wrapper flag means updating both the case branch and this heredoc
# in the same diff.
print_help() {
  cat <<'EOF'
Usage: claude-docker [OPTIONS] [WORKSPACE...] [-- CLAUDE_FLAGS...]

Hardened Docker wrapper for Claude Code. Wrapper flags and workspace paths
are parsed before `--`; anything after `--` is forwarded verbatim to the
`claude` binary inside the container.

Workspaces:
  WORKSPACE...        One or more host directories to mount at
                      /workspaces/<basename>. Defaults to $PWD when omitted.
                      First workspace becomes the container's working dir;
                      every additional workspace is passed to claude as
                      --add-dir so the agent can read/write across all of them.
  +PATH               Extra workspace given relative to the dev root
                      (CLAUDE_DOCKER_DEV_ROOT, exported by the cd-* launchers):
                      cd-cis +clients/asr/asr-switch -- --continue
                      relaunches a box with one more mount and resumes its
                      last conversation (same working dir, persistent volume).

Wrapper flags:
  -h, --help          Print this help and exit 0 without starting Docker.
  --yolo              Pass --dangerously-skip-permissions to claude.
  --ephemeral         Skip the claude-code-root/claude-code-home named
                      volumes. No OAuth token, gh login, shell history, or
                      session history persists across runs.
  --ro                Mount every workspace read-only (review / audit mode).
  --tools             Mount this launcher's OWN directory read-WRITE. By
                      default, if a broad workspace mount sweeps the launcher
                      dir in (e.g. mounting all of C:\dev pulls it in under
                      tools/), that one directory is overlaid read-only so a
                      --yolo container can't rewrite the host launcher or its
                      shipped hooks and have the host run them on the next
                      start. Only the launcher dir is pinned — the rest of the
                      workspace, including everything else under tools/, stays
                      writable. Pass --tools only when you need to edit the
                      launcher itself from inside the container.
  --with LIST         Features this box gets on top of the base image, comma
                      separated, repeatable (lists unite): e.g. --with flutter
                      or --with dotnet,sql. `full` is every feature. Names come
                      from features/ beside this script; an unknown one stops
                      the launch. --aws adds aws, --ado/--ado-admin azure,
                      --tfe/--tofu terraform. With no --with a box gets the
                      base image only (spec 0014 REQ-15). The image is
                      composed and cached on first use; a changed recipe or
                      base rebuilds it at the next launch, and a failed
                      build starts the box on its last good image.
  --aws               Opt in to AWS: mount ~/.aws/config + ~/.aws/sso (:ro)
                      so SSO profiles work. NO ambient AWS_* is forwarded
                      (an ambient static key outranks AWS_PROFILE and would
                      silently shadow a mounted SSO profile). Static IAM keys
                      — from host env AWS_ACCESS_KEY_ID/_SECRET_ACCESS_KEY/
                      _SESSION_TOKEN, or from 1Password via
                      CLAUDE_DOCKER_AWS_OP_REF (fields access_key_id,
                      secret_access_key, optional session_token / region) —
                      are materialized into a NAMED profile inside the
                      container (CLAUDE_DOCKER_AWS_STATIC_PROFILE, default
                      "aegon"). Pick a tenant explicitly with --profile;
                      there is no silent default identity.
  --gh                Opt in to GitHub: forward GH_TOKEN / GITHUB_TOKEN and
                      unmask in-container gh login state. When neither is
                      set, 1Password fallback via CLAUDE_DOCKER_GITHUB_OP_REF
                      (`op read` on host); setting the ref makes 1Password
                      authoritative and skips the gh-login fallback. With
                      CLAUDE_DOCKER_GITHUB_PROFILE set, uses that named
                      profile instead: its own token, nothing from the default.
  --glab              Opt in to GitLab: forward GITLAB_TOKEN, sourced from
                      the host env var or, when unset, 1Password via
                      CLAUDE_DOCKER_GITLAB_OP_REF (`op read` on host). No
                      glab-cli config is mounted and no on-disk login is read
                      — GitLab auth is token-only, so set the op-ref (or an
                      explicit GITLAB_TOKEN) or --glab has no GitLab auth.
                      Hosts: the git credential helper covers only
                      CLAUDE_DOCKER_GITLAB_HOSTS (comma list, default
                      gitlab.com), and GITLAB_HOST is forwarded as glab's
                      default host. Neither is read from the glab config;
                      the SBP launchers set both to sbp.gitlab.
  --tfe               Opt in to Terraform Cloud (app.terraform.io): mount
                      ~/.terraform.d/credentials.tfrc.json (:ro) when
                      present and forward TF_TOKEN_app_terraform_io;
                      unmask in-container `terraform login` state.
  --tofu              Opt in to OpenTofu against app.terraform.io: mount
                      ~/.tofurc (:ro) when present, mount the shared
                      ~/.terraform.d/credentials.tfrc.json (:ro), and
                      forward TF_TOKEN_app_terraform_io; unmask
                      in-container `tofu login` state.
  --ado               Opt in to Azure DevOps: forward AZURE_DEVOPS_EXT_PAT
                      and install a system-level git credential helper for
                      dev.azure.com (token read at auth time, never in the
                      URL) so in-container `git clone` against private Azure
                      Repos works without prompting. With
                      CLAUDE_DOCKER_ADO_PROFILE set, uses that named profile
                      instead: its own PAT and orgs, nothing from the default.
  --ado-admin         Opt in to an ELEVATED Azure DevOps PAT: forward
                      AZURE_DEVOPS_ADMIN_PAT alongside (not instead of)
                      --ado's AZURE_DEVOPS_EXT_PAT, for admin work such as
                      service connections and service accounts. Host env var
                      when set, else 1Password via
                      CLAUDE_DOCKER_ADO_ADMIN_OP_REF (`op read` on host).
                      Deliberately NOT wired into git or `az devops`: callers
                      must name it explicitly, so routine calls keep the
                      everyday PAT. Usually paired with --ado.
  --jira              Opt in to Atlassian Jira (Cloud): forward
                      JIRA_USER_EMAIL / JIRA_BASE_URL / JIRA_API_TOKEN so
                      in-container scripts can hit the Jira REST API
                      (Basic auth = email:api-token). 1Password fallback
                      via CLAUDE_DOCKER_JIRA_OP_REF (`op read` on host).
  --supabase          Opt in to Supabase: forward SUPABASE_ACCESS_TOKEN so
                      the Supabase MCP server (and any in-container script)
                      can reach the Management API. 1Password fallback via
                      CLAUDE_DOCKER_SUPABASE_OP_REF (`op read` on host).
                      Reference it from the MCP entry's env as
                      "${SUPABASE_ACCESS_TOKEN}", never a pasted literal.
  --cloudflare        Opt in to Cloudflare: forward CLOUDFLARE_API_TOKEN (plus
                      the non-secret CLOUDFLARE_ACCOUNT_ID when set) so
                      wrangler and any in-container script can reach the
                      Cloudflare API. 1Password fallback via
                      CLAUDE_DOCKER_CLOUDFLARE_OP_REF (`op read` on host).
                      No mount and no `wrangler login`: the OAuth flow needs a
                      host browser and would persist in the container volume,
                      so token-only is the whole auth path. Run wrangler as
                      `npx wrangler@3`: v4 needs Node >=22, image has 20.
  --openrouter        Opt in to OpenRouter: forward OPENROUTER_API_KEY so
                      in-container scripts can reach the OpenRouter API. Host
                      env var when set, else 1Password via
                      CLAUDE_DOCKER_OPENROUTER_OP_REF (`op read` on host). No
                      mount and no CLI fallback: OpenRouter ships no CLI, so
                      there is no on-disk login to read and the token is the
                      whole auth path — set the op-ref (or an explicit
                      OPENROUTER_API_KEY) or --openrouter has no OpenRouter
                      auth. Point it at a LOW-CAP dev key. Anything forwarded
                      into a container shows up in host process listings and
                      can reach shell history and session transcripts, so the
                      key a deployed Worker uses must be a SEPARATE key that
                      never enters a sandbox: a leak here then costs one cheap
                      rotation, not a production rotation plus a redeploy.
  --sonar             Opt in to SonarCloud: forward SONAR_TOKEN (plus the
                      non-secret SONAR_HOST_URL when set) so in-container
                      scripts can read quality-gate status and measures over
                      the Web API. Host env var when set, else 1Password via
                      CLAUDE_DOCKER_SONAR_OP_REF (`op read` on host). No mount
                      and no CLI fallback: sonar-scanner takes its token from
                      the environment or a CLI argument and writes no login
                      file, so there is no on-disk second source. Mint a
                      SonarCloud USER token, not a project analysis token —
                      analysis tokens are bound to one project and 404 on
                      every other, which is indistinguishable from an
                      unauthorized read of a private project.
  --cis               Opt in to CIS: forward CIS_API_KEY for the cis-local
                      MCP server. Host env var when set, else 1Password via
                      CLAUDE_DOCKER_CIS_OP_REF (`op read` on host). Reference
                      it from the MCP entry's env as "${CIS_API_KEY}", never
                      a pasted literal: ~/.claude.json is on the shared volume.
  --npm-feed          Opt in to the sbp-controltower npm feed: set
                      NPM_FEED_PASSWORD to the base64 of the --ado PAT (the
                      form .npmrc `_password` takes). Requires --ado.
                      Reference it from ~/.npmrc as
                      `_password=${NPM_FEED_PASSWORD}`; unset, npm skips
                      auth for that feed only.
  --mepdb             Opt in to the myEntryPoint test Postgres: forward
                      POSTGRES_TEST_URL so the in-container test suite can
                      reach the brain test database. Host env var when set,
                      else 1Password via CLAUDE_DOCKER_MEPDB_OP_REF (`op read`
                      on host). The ref has a built-in default, like
                      several other flags' refs, because the flag
                      names one specific database rather than a class of
                      service:
                        op://claude-docker/brain-test-postgres/dsn
                      Point the var elsewhere to override it, or set it to ""
                      to switch the 1Password path off. The value is a full
                      DSN, password included — keep it on a throwaway test
                      instance, never a database holding real data.
  --braindb           Opt in to the Brain (laslo/brain) test Postgres: forward
                      BRAIN_TEST_DSN so Brain's in-container test suite can
                      reach its laslo_brain_test database. Same shape as
                      --mepdb, including the defaulted ref, via
                      CLAUDE_DOCKER_BRAINDB_OP_REF:
                        op://claude-docker/laslo-brain-test-postgres/dsn
                      Set it to "" to switch the 1Password path off. Not the
                      myEntryPoint "brain" database --mepdb names: Brain has
                      its own disposable container, brain-test-postgres.
                      The box joins that container's docker network and its
                      DSN is rewritten to brain-test-postgres:5432, so the
                      container must be running at launch (cd-brain starts
                      it). Cannot combine with --host-net.
  --brain             Opt in to the remote Brain MCP (brain.karansjet.dev,
                      behind Cloudflare Access): forward
                      BRAIN_CF_ACCESS_CLIENT_ID / _SECRET and seed a
                      user-scope "brain" MCP entry that references them.
                      CLAUDE_DOCKER_BRAIN=1 does the same; every cd-* launcher
                      exports it. Defaulted refs, overridable via
                      CLAUDE_DOCKER_BRAIN_CF_ID_OP_REF / _SECRET_OP_REF:
                        op://claude-docker/brain-cf-access/username
                        op://claude-docker/brain-cf-access/credential
                      Set either to "" to switch its 1Password path off.
  --brain-notion      Opt in to Brain's Notion mirror test credentials:
                      forward BRAIN_NOTION_TOKEN (host env var, else op read
                      via CLAUDE_DOCKER_BRAIN_NOTION_OP_REF, defaulted to
                        op://claude-docker/brain-notion-token/credential
                      "" switches the 1Password path off) and the non-secret
                      BRAIN_NOTION_TEST_DATABASE_ID from the env or the env
                      file. Either missing: one warning, and the box starts
                      as if the flag were absent.
  --rr-e2e            Opt in to the RingRecipe live E2Es: forward both test
                      accounts (E2E_EMAIL/E2E_PASSWORD and E2E2_*) plus the
                      non-secret SUPABASE_URL / SUPABASE_ANON_KEY, so
                      Flutter/tool/e2e.sh can sign in. Host env vars when set,
                      else 1Password for the four account fields, via
                      CLAUDE_DOCKER_RR_E2E_OP_ITEM and
                      CLAUDE_DOCKER_RR_E2E2_OP_ITEM. Those name an ITEM, not a
                      field — username and password are read from each — and
                      both default, like --mepdb's, because the flag names one
                      project rather than a class of service:
                        op://claude-docker/RingRecipe e2e account
                        op://claude-docker/RingRecipe e2e2 account
                      Set either to "" to switch its 1Password path off. The URL
                      and anon key belong in the env file instead: neither is a
                      secret (the anon key ships inside the deployed web bundle)
                      and 1Password deliberately holds neither. Not folded into
                      --supabase, which carries an account-wide Management-API
                      PAT — a different credential, a different blast radius.
  --hetzner-infra     Opt in to Hetzner Cloud infrastructure changes: forward
                      HCLOUD_TOKEN (read by the hcloud CLI and the Terraform /
                      OpenTofu hcloud provider). Host env var when set, else
                      1Password via CLAUDE_DOCKER_HETZNER_OP_REF, defaulted to
                        op://claude-docker-infra/hcloud-mep/token
                      and read with a SEPARATE service account whose token is
                      in CLAUDE_DOCKER_HETZNER_OP_TOKEN_FILE (default
                      ~/.config/op/infra-service-account-token), never the
                      everyday one. Other flags still read from the everyday
                      vault in the same launch. A token file that is missing,
                      empty or not starting with `ops_` (a 1Password
                      service-account token; usually the Hetzner token pasted
                      into the wrong file) aborts the launch. A Read & Write
                      token can delete the server and its backups — use it
                      for provisioning, firewall changes and restore drills,
                      not daily work.
  --claude-auth       Share the HOST Claude login with the container:
                      mounts a staging copy of <config-dir>/.credentials.json
                      over /home/claude/.claude/.credentials.json, kept in
                      two-way sync with the host file every 5 seconds while
                      the box runs, so host re-logins and in-box token
                      refreshes reach each other without a relaunch. Ends the
                      periodic in-container 401 / "run /login". Security: a
                      --yolo container can then read/write your real Claude
                      credential — a prompt-injected workspace file could
                      exfiltrate it. Off by default. Env:
                      CLAUDE_DOCKER_CONFIG_DIR sets the source.
  --host-net          Run the container on the HOST network namespace
                      (docker run --network host) instead of the default
                      bridge. Needed when a corporate VPN lowers the host
                      uplink MTU below Docker's bridge MTU (1500): Docker
                      Desktop's bridge/NAT egress ignores the container/bridge
                      MTU and silently drops oversized TLS handshake packets,
                      which surfaces as a bogus API certificate/connection
                      error ("UNKNOWN_CERTIFICATE_VERIFICATION_ERROR") even
                      though the Claude login is valid. Host networking uses
                      the host uplink (correct MTU) directly and sidesteps it.
                      Trade-off: the container loses network isolation — it can
                      reach host localhost/LAN services (with WSL2 mirrored
                      networking, that is the Windows localhost). The
                      filesystem sandbox, dropped caps, and no-new-privileges
                      are unchanged. Off by default. Env: CLAUDE_DOCKER_NETWORK
                      (set to any docker network name, e.g. "host").
  --iterm             Wrap claude in tmux -CC (iTerm2 control mode → native
                      panes). Equivalent to CLAUDE_DOCKER_TMUX=cc.
  --tmux              Wrap claude in plain tmux (works in any terminal).
                      Equivalent to CLAUDE_DOCKER_TMUX=1.
  --claude-dir=PATH   Use PATH as the host Claude config dir instead of
                      ~/.claude. Affects agents, commands, skills, CLAUDE.md,
                      statusline, and inat user rules (PATH/../.inat/rules).
                      Env: CLAUDE_DOCKER_CONFIG_DIR.
  --no-bus            Skip the agent-bus mailbox mount for this launch. By
                      default, when CLAUDE_DOCKER_BUS_DIR names an existing
                      host dir, the box gets its OWN mailbox only:
                      <bus>/<key> at /bus (rw) with <bus>/<key>/in over it
                      read-only, so the box can post to the host but cannot
                      read other boxes' mail or plant mail "from the host".
                      <key> is the first workspace's path relative to the
                      bus dir's parent, '/' -> '.' (laslo/ringrecipe ->
                      laslo.ringrecipe). Sets AGENT_BUS_DIR=/bus and
                      AGENT_BUS_SELF=<key> in the box, and points
                      SLACK_OUTBOX_QUEUE at /bus/.slack-outbox/queue, which
                      the host broker watches. Warns and launches without a
                      mailbox when CLAUDE_DOCKER_BUS_DIR names a dir that does
                      not exist, or when <key> is not a safe name (anything
                      outside A-Za-z0-9._-, or a leading '.').
  --stage PROJECT     Let the box run PROJECT's compose stack through the
                      host stage broker (no Docker in the box). Registers the
                      box's mailbox key for PROJECT just before launch, sets
                      STAGE_QUEUE=/bus/.stage in the box, and tears the stack
                      and its volumes down when the box exits. Refused when a
                      live box already has the key. Needs the mailbox (not
                      with --no-bus) and CLAUDE_DOCKER_STAGE_BROKER, the
                      host's stage_broker.py (set by the cd-* launchers).
                      Without --stage the box is staged anyway when the
                      broker has a stack whose project_dir is the first
                      workspace; if that fails it warns once and launches
                      without stage.
  --no-stage          Skip that lookup: no stage unless --stage is given.
  --cwd DIR           Start claude in DIR, relative to the first workspace,
                      instead of at its root (cd-ct --cwd SBP.DataChecks).
                      For a workspace that groups several repos: project
                      config such as .claude/settings.local.json is looked up
                      from the start dir. Mounts, box key and mailbox are
                      unchanged. DIR must be an existing directory inside the
                      first workspace; absolute paths and '..' are refused.

Separator:
  --                  Ends wrapper-flag parsing. Everything after is passed
                      to `claude`, e.g. `claude-docker ~/repo -- --resume`.

Environment:
  CLAUDE_DOCKER_TMUX       1  → plain tmux wrapper (same as --tmux).
                           cc → tmux -CC iTerm2 control mode (same as
                           --iterm).
  CLAUDE_DOCKER_IMAGE      Override the image tag (default: claude-code:local).
                           Used by child images that extend this one and want to
                           reuse this wrapper.
  CLAUDE_DOCKER_CONFIG_DIR Override the host Claude config dir (same as
                           --claude-dir=PATH).
  CLAUDE_DOCKER_BUS_DIR    Host agent-bus dir (see --no-bus). Unset or
                           missing: no mailbox is mounted.
  CLAUDE_DOCKER_BOX        Launcher name, set by launchers/_lib.sh. Becomes
                           the container label claude-docker.box (empty when
                           run.sh is called directly); cd-up reads it.
  CLAUDE_DOCKER_NO_TOKEN_PROBE
                           1 → skip the launch-time token check. By default
                           each credential flag gets one identity request
                           (2 s cap, in parallel); a rejected token prints a
                           warning and the launch goes on. Offline: silent.
  CLAUDE_DOCKER_ADO_ORG    Azure DevOps org(s), comma-separated, for that
                           check on --ado / --ado-admin (set by cd-ct,
                           cd-ws13). Unset: no ADO check.
  CLAUDE_DOCKER_ADO_LABEL  Statusline label for a default --ado box, shown
                           as ado:<label> (set by cd-ct, cd-ws13). Display
                           only; launching env only; a profile ignores it.
  CLAUDE_DOCKER_ADO_PROFILE
                           Named ADO profile for --ado (set by cd-apg; read
                           from the launching env only, never the env file).
                           The PAT comes only from
                           CLAUDE_DOCKER_ADO_<NAME>_OP_REF and the orgs from
                           CLAUDE_DOCKER_ADO_<NAME>_ORGS (comma list); git
                           offers the PAT to those orgs only. No fallback to
                           the default PAT; anything missing aborts, even with
                           CLAUDE_DOCKER_OP_OPTIONAL=1. --ado-admin is refused.
  CLAUDE_DOCKER_GITHUB_PROFILE
                           Named GitHub profile for --gh (set by cd-inat; read
                           from the launching env only, never the env file).
                           The token comes only from
                           CLAUDE_DOCKER_GITHUB_<NAME>_OP_REF; a host
                           GH_TOKEN/GITHUB_TOKEN is dropped, git offers the
                           token to github.com only and the stored gh login
                           stays masked. Anything missing aborts, even with
                           CLAUDE_DOCKER_OP_OPTIONAL=1.

Credentials are off by default; combine opt-ins as needed:
  claude-docker --aws --gh ~/repo

Git identity (user.name, user.email) is forwarded automatically from the
host's global git config as GIT_AUTHOR_* / GIT_COMMITTER_* env vars so
in-container `git commit` works without a `-c user.email=...` override.
Not gated: identity is already public on every commit you've ever made.
Signing, credential helpers, and hooks are NOT forwarded.

If <config-dir>/settings.docker.json exists it is mounted read-only as a
seed and copied onto a writable settings.json on every container start, so
in-session writes like /effort work and reset to the seed next start; the
regular settings.json is never forwarded automatically.
EOF
}

# Wrapper flags and workspace paths before `--`; verbatim claude flags after.
# See `print_help` above or `claude-docker --help` for the flag list.
WORKSPACES=()
CLAUDE_FLAGS=()
EPHEMERAL=0
RO_WORKSPACES=0
WITH_TOOLS_RW=0
WITH_AWS=0
WITH_GH=0
WITH_GLAB=0
WITH_TFE=0
WITH_TOFU=0
WITH_ADO=0
WITH_ADO_ADMIN=0
WITH_JIRA=0
WITH_SUPABASE=0
WITH_CLOUDFLARE=0
WITH_OPENROUTER=0
WITH_SONAR=0
WITH_CIS=0
WITH_NPM_FEED=0
WITH_MEPDB=0
WITH_BRAINDB=0
# Exported by launchers/_lib.sh, so every cd-* box gets Brain while a bare
# run.sh stays opt-in (same split as CLAUDE_DOCKER_BUS_DIR).
WITH_BRAIN=0
[ "${CLAUDE_DOCKER_BRAIN:-}" = "1" ] && WITH_BRAIN=1
WITH_BRAIN_NOTION=0
WITH_RR_E2E=0
WITH_HETZNER_INFRA=0
WITH_CLAUDE_AUTH=0
WITH_BUS=1
STAGE_PROJECT=
STAGE_AUTO=0
WITH_STAGE_LOOKUP=1
want_stage=0
CWD_SUB=
want_cwd=0
cwd_set=0
FEATURES_NAMED=
want_with=0
NETWORK="${CLAUDE_DOCKER_NETWORK:-}"
CLAUDE_CONFIG_DIR="${CLAUDE_DOCKER_CONFIG_DIR:-$HOME/.claude}"
saw_sep=0
for arg in "$@"; do
  if [ "$want_stage" = "1" ]; then STAGE_PROJECT=$arg; want_stage=0; continue; fi
  if [ "$want_cwd" = "1" ]; then CWD_SUB=$arg; want_cwd=0; cwd_set=1; continue; fi
  if [ "$want_with" = "1" ]; then FEATURES_NAMED="$FEATURES_NAMED,$arg"; want_with=0; continue; fi
  if [ "$arg" = "--" ]; then saw_sep=1; continue; fi
  if [ "$saw_sep" = "1" ]; then
    CLAUDE_FLAGS+=("$arg"); continue
  fi
  case "$arg" in
    -h|--help)      print_help; exit 0 ;;
    --yolo)         CLAUDE_FLAGS+=("--dangerously-skip-permissions") ;;
    --ephemeral)    EPHEMERAL=1 ;;
    --ro)           RO_WORKSPACES=1 ;;
    --tools)        WITH_TOOLS_RW=1 ;;
    --aws)          WITH_AWS=1 ;;
    --gh)           WITH_GH=1 ;;
    --glab)         WITH_GLAB=1 ;;
    --tfe)          WITH_TFE=1 ;;
    --tofu)         WITH_TOFU=1 ;;
    --ado)          WITH_ADO=1 ;;
    --ado-admin)    WITH_ADO_ADMIN=1 ;;
    --jira)         WITH_JIRA=1 ;;
    --supabase)     WITH_SUPABASE=1 ;;
    --cloudflare)   WITH_CLOUDFLARE=1 ;;
    --openrouter)   WITH_OPENROUTER=1 ;;
    --sonar)        WITH_SONAR=1 ;;
    --cis)          WITH_CIS=1 ;;
    --npm-feed)     WITH_NPM_FEED=1 ;;
    --mepdb)        WITH_MEPDB=1 ;;
    --braindb)      WITH_BRAINDB=1 ;;
    --brain)        WITH_BRAIN=1 ;;
    --brain-notion) WITH_BRAIN_NOTION=1 ;;
    --rr-e2e)       WITH_RR_E2E=1 ;;
    --hetzner-infra) WITH_HETZNER_INFRA=1 ;;
    --claude-auth)  WITH_CLAUDE_AUTH=1 ;;
    --host-net)     NETWORK=host ;;
    --iterm)        CLAUDE_DOCKER_TMUX=cc ;;
    --tmux)         CLAUDE_DOCKER_TMUX=1 ;;
    --claude-dir=*) CLAUDE_CONFIG_DIR="${arg#--claude-dir=}" ;;
    --no-bus)       WITH_BUS=0 ;;
    --stage)        want_stage=1 ;;
    --no-stage)     WITH_STAGE_LOOKUP=0 ;;
    --stage=)       want_stage=1; break ;;
    --stage=*)      STAGE_PROJECT="${arg#--stage=}" ;;
    --cwd)          want_cwd=1 ;;
    --cwd=)         want_cwd=1; break ;;
    --cwd=*)        CWD_SUB="${arg#--cwd=}"; cwd_set=1 ;;
    --with)         want_with=1 ;;
    --with=)        want_with=1; break ;;
    --with=*)       FEATURES_NAMED="$FEATURES_NAMED,${arg#--with=}" ;;
    -*)            echo "claude-docker: unknown flag '$arg' (use -- to pass flags to claude)" >&2; exit 1 ;;
    +*)             # Workspace relative to the dev root, e.g. +clients/asr/asr-switch.
                    # The root comes from the cd-* launchers (_lib.sh), so a box
                    # that outgrew its mounts is relaunched with one extra word.
                    [ -n "${CLAUDE_DOCKER_DEV_ROOT:-}" ]                       || { echo "claude-docker: '$arg' needs CLAUDE_DOCKER_DEV_ROOT (set by the cd-* launchers)" >&2; exit 1; }
                    [ -d "$CLAUDE_DOCKER_DEV_ROOT/${arg#+}" ]                       || { echo "claude-docker: '$arg': no such directory under $CLAUDE_DOCKER_DEV_ROOT" >&2; exit 1; }
                    WORKSPACES+=("$CLAUDE_DOCKER_DEV_ROOT/${arg#+}") ;;
    *)              WORKSPACES+=("$arg") ;;
  esac
done
[ "${#WORKSPACES[@]}" -eq 0 ] && WORKSPACES=("$PWD")
# A dangling --stage, or a name the broker would refuse after the op reads.
case "$want_stage:$STAGE_PROJECT" in
  0:) ;;
  1:*|*:*[!a-z0-9_-]*|0:[!a-z0-9]*)
    echo "claude-docker: --stage needs a project name ([a-z0-9][a-z0-9_-]*)" >&2; exit 1 ;;
esac
# Features (spec 0014): from --with and the credential flags only, never from a
# workspace file, so nothing a box writes widens its next launch. Checked here,
# before any build, 1Password read, token probe or stage registration (REQ-5).
# FEATURES_DEFAULT is what a launch naming no feature gets: the base only.
FEATURES_DEFAULT=
# shellcheck source=lib/features.sh
. "$SELF_DIR/lib/features.sh"
[ "$want_with" = "1" ] && { echo "claude-docker: --with needs a feature list (e.g. --with go)" >&2; exit 1; }
features_want=${FEATURES_NAMED#,}
[ -n "$features_want" ] || features_want=$FEATURES_DEFAULT
features_want="$features_want $(features_from_flags "$WITH_AWS" "$WITH_ADO" "$WITH_ADO_ADMIN" "$WITH_TFE" "$WITH_TOFU")"
features_resolve "$SELF_DIR/features" "$features_want" || exit 1
# Expand a leading ~/ in CLAUDE_CONFIG_DIR — needed when set via env var, where
# the shell does not perform tilde expansion. Pattern is "~/" not "~" so a
# user-tilde form like "~alice/path" is not silently misresolved as "$HOME/alice/path".
# shellcheck disable=SC2088  # literal "~/" is the intended case pattern, not a tilde-expansion target
case "$CLAUDE_CONFIG_DIR" in "~/"*) CLAUDE_CONFIG_DIR="$HOME/${CLAUDE_CONFIG_DIR#\~/}" ;; esac

MOUNT_ARGS=()
ENV_ARGS=(-e TERM)
CONTAINER_PATHS=()

ws_suffix=""
[ "$RO_WORKSPACES" = "1" ] && ws_suffix=":ro"

# Parallel arrays (not associative) so macOS system bash 3.2 works.
# Counter-based iteration avoids ${!arr[@]} which trips set -u on empty arrays.
SEEN_NAMES=()
SEEN_PATHS=()
# The agent-bus dir, resolved here so the loop can hide it from a broad mount
# (see below). Taken regardless of --no-bus: the point is what the workspace
# mount exposes, not whether this box gets a mailbox.
BUS_HIDE=""
if [ -n "${CLAUDE_DOCKER_BUS_DIR:-}" ] && [ -d "$CLAUDE_DOCKER_BUS_DIR" ]; then
  BUS_HIDE=$(cd "$CLAUDE_DOCKER_BUS_DIR" && pwd)
fi
for ws in "${WORKSPACES[@]}"; do
  abs=$(cd "$ws" && pwd)
  name=$(basename "$abs")
  case "$name" in
    *[!A-Za-z0-9._-]*|"")
      echo "claude-docker: workspace basename '$name' contains characters that break 'docker -v' parsing; allowed: [A-Za-z0-9._-]" >&2
      exit 1 ;;
  esac
  n=${#SEEN_NAMES[@]}
  i=0
  dup=0
  while [ "$i" -lt "$n" ]; do
    # The same tree given twice (a launcher default plus a +PATH naming it
    # again) collapses to one mount rather than tripping the collision check.
    if [ "${SEEN_PATHS[$i]}" = "$abs" ]; then
      dup=1
      break
    fi
    if [ "${SEEN_NAMES[$i]}" = "$name" ]; then
      echo "claude-docker: workspace basename collision — '$abs' and '${SEEN_PATHS[$i]}' both map to /workspaces/$name" >&2
      exit 1
    fi
    i=$((i + 1))
  done
  [ "$dup" = 1 ] && continue
  SEEN_NAMES+=("$name")
  SEEN_PATHS+=("$abs")
  MOUNT_ARGS+=("-v" "$abs:/workspaces/$name$ws_suffix")
  # Safeguard: if this launcher's own directory got swept into a broad
  # workspace mount (e.g. mounting all of C:\dev pulls it in under tools/),
  # overlay just that one directory read-only. An in-container (root, --yolo)
  # process could otherwise rewrite the host launcher or its shipped hooks/ and
  # have the host execute them on the next start (container -> host
  # persistence). Only the launcher dir is pinned — the rest of the workspace,
  # including everything else under tools/, stays writable. Docker resolves the
  # nested bind mount by path depth, so the :ro child wins over the rw parent;
  # the kernel enforces it (root + DAC_OVERRIDE/FOWNER can't write through ro).
  # The "$abs"/* pattern matches only when SELF_DIR is strictly below the
  # workspace, so mounting the launcher dir itself stays fully writable.
  # --tools opts back into rw; --ro already makes the whole parent read-only.
  if [ "$RO_WORKSPACES" != "1" ] && [ "$WITH_TOOLS_RW" != "1" ]; then
    case "$SELF_DIR" in
      "$abs"/*)
        sub="${SELF_DIR#"$abs"}"
        MOUNT_ARGS+=("-v" "$SELF_DIR:/workspaces/$name$sub:ro") ;;
    esac
  fi
  # Same sweep, for the agent bus: mounting the dev root pulls in every box's
  # mailbox, so the box could read other boxes' mail and plant "host" mail in
  # their in/ dirs. Mask it with an empty tmpfs; the box's own mailbox still
  # arrives at /bus via the bus block below. Applies under --ro as well,
  # because reading other boxes' mail is the leak.
  case "$BUS_HIDE" in
    "$abs"/*) MOUNT_ARGS+=("--tmpfs" "/workspaces/$name${BUS_HIDE#"$abs"}") ;;
  esac
  CONTAINER_PATHS+=("/workspaces/$name")
done
CWD="${CONTAINER_PATHS[0]}"
# --cwd: resolve DIR with symlinks followed and keep it only when it stays
# inside the first workspace. The box gets the resolved path, because a
# symlink with an absolute host target would dangle inside the container.
if [ "$want_cwd" = "1" ] || [ "$cwd_set" = "1" ]; then
  case "$want_cwd:$CWD_SUB" in
    1:*|0:)  echo "claude-docker: --cwd needs a directory relative to the first workspace" >&2; exit 1 ;;
    0:/*)    echo "claude-docker: --cwd '$CWD_SUB' is absolute; give it relative to the first workspace" >&2; exit 1 ;;
    0:..|0:../*|0:*/..|0:*/../*)
             echo "claude-docker: --cwd '$CWD_SUB' must not contain '..'" >&2; exit 1 ;;
  esac
  ws_real=$(cd "${SEEN_PATHS[0]}" && pwd -P)
  sub_real=$(cd "${SEEN_PATHS[0]}/$CWD_SUB" 2>/dev/null && pwd -P) \
    || { echo "claude-docker: --cwd '$CWD_SUB': no such directory in ${SEEN_PATHS[0]}" >&2; exit 1; }
  case "$sub_real" in
    "$ws_real")    ;;
    "$ws_real"/*)  CWD="$CWD${sub_real#"$ws_real"}" ;;
    *) echo "claude-docker: --cwd '$CWD_SUB' leads outside ${SEEN_PATHS[0]}" >&2; exit 1 ;;
  esac
fi

# box_key PARENT: the box's name, from its first workspace — the path below
# PARENT with / turned into . (clients/asr/asr-kb -> clients.asr.asr-kb), or
# the bare basename when the workspace isn't under PARENT. Unique per tree,
# which is what both the agent-bus mailbox and the uv venv need.
box_key() {
  case "${SEEN_PATHS[0]}" in
    "$1"/*) k="${SEEN_PATHS[0]#"$1"/}"; printf '%s' "${k//\//.}" ;;
    *)      basename "${SEEN_PATHS[0]}" ;;
  esac
}

# uv venvs off the workspace mount. uv's default in-tree .venv lands on the
# 9p/drvfs bind of C:\, where syncing a many-file package (mkdocs-material,
# ~13.6k files) outlasts any tool timeout; $HOME is ext4 and persists. $HOME is
# one claude-code-root volume shared by every box, hence the per-box key. Not
# per project: a box mounting several uv projects (cd-dev, cd-asr-ref) shares
# one venv that uv re-syncs on each switch. Cache and venv share a filesystem,
# so uv's default hardlink mode works and UV_LINK_MODE is left alone. A repo
# that needs its in-tree .venv: UV_PROJECT_ENVIRONMENT=.venv uv sync.
venv_key=$(box_key "${CLAUDE_DOCKER_DEV_ROOT:-/nonexistent}")
case "$venv_key" in
  *[!A-Za-z0-9._-]*|""|.*) ;;
  *) ENV_ARGS+=("-e" "UV_PROJECT_ENVIRONMENT=/home/claude/.venvs/$venv_key") ;;
esac

# Agent bus: give the box its own mailbox, and only its own. Hub shape — the
# host sees every <bus>/<key>, a box sees one — so a box's sender identity is
# the directory the host chose, not anything the box claims, and one box can
# never read another's mail (ASR and Aegon boxes stay apart). in/ is overlaid
# read-only (deeper bind wins, as with the launcher overlay above) so a
# compromised session cannot plant "host" mail for the next one. Applies under
# --ro and --ephemeral too: the bus is not the workspace. Gated on an existing
# CLAUDE_DOCKER_BUS_DIR, so a wrapper without one behaves exactly as before.
BUS_DIR="${CLAUDE_DOCKER_BUS_DIR:-}"
if [ "$WITH_BUS" = "1" ] && [ -n "$BUS_DIR" ]; then
  if [ -d "$BUS_DIR" ]; then
    BUS_DIR=$(cd "$BUS_DIR" && pwd)
    bus_key=$(box_key "$(dirname "$BUS_DIR")")
    case "$bus_key" in
      *[!A-Za-z0-9._-]*|""|.*)
        echo "claude-docker: agent-bus key '$bus_key' is not a safe name; launching without a mailbox" >&2 ;;
      *)
        mkdir -p "$BUS_DIR/$bus_key/in" "$BUS_DIR/$bus_key/out"
        MOUNT_ARGS+=("-v" "$BUS_DIR/$bus_key:/bus" "-v" "$BUS_DIR/$bus_key/in:/bus/in:ro")
        ENV_ARGS+=("-e" "AGENT_BUS_DIR=/bus" "-e" "AGENT_BUS_SELF=$bus_key"
                   "-e" "SLACK_OUTBOX_QUEUE=/bus/.slack-outbox/queue") ;;
    esac
  else
    echo "claude-docker: CLAUDE_DOCKER_BUS_DIR=$BUS_DIR does not exist; launching without a mailbox" >&2
  fi
fi
# --stage rides on the mailbox: the request queue is /bus/.stage and the
# broker's identity for the box is the bus key. Checked here, registered just
# before docker run (see lib/stage.sh).
if [ -n "$STAGE_PROJECT" ]; then
  [ -n "${bus_key:-}" ] && [ -d "$BUS_DIR/$bus_key" ] \
    || { echo "claude-docker: --stage needs the agent-bus mailbox (CLAUDE_DOCKER_BUS_DIR, not --no-bus)" >&2; exit 1; }
  [ -n "${CLAUDE_DOCKER_STAGE_BROKER:-}" ] \
    || { echo "claude-docker: --stage needs CLAUDE_DOCKER_STAGE_BROKER (set by the cd-* launchers)" >&2; exit 1; }
fi

# --glab deliberately does NOT mount the host glab-cli config. GitLab auth
# in-container comes solely from GITLAB_TOKEN (host env or the
# CLAUDE_DOCKER_GITLAB_OP_REF 1Password op-ref below), so no on-disk glab
# login can act as a silent token source. The /home/claude/.config/glab-cli dir is
# always tmpfs-masked (see the mask block near the docker run assembly) so a
# stray in-container `glab auth login` can't persist and shadow the op-ref
# either. This forces the proper 1Password (or explicit env) path.

# Scoped AWS mount: only non-secret config + short-lived SSO bearer cache.
# Excludes ~/.aws/credentials (long-lived access keys) and ~/.aws/cli/cache
# (cached assume-role STS). Static keys are NOT forwarded as ambient AWS_*;
# they're collected below (host env or CLAUDE_DOCKER_AWS_OP_REF) and handed to
# the container under CLAUDE_DOCKER_AWS_STATIC_* transport vars, which
# entrypoint.sh writes into ~/.aws/credentials as a named profile — see the
# --aws static-credential block further down.
# ~/.aws itself is a per-box tmpfs (mask block below), so those keys never
# reach the shared claude-code-root volume.
if [ "$WITH_AWS" = "1" ]; then
  [ -f "$HOME/.aws/config" ] && MOUNT_ARGS+=("-v" "$HOME/.aws/config:/home/claude/.aws/config:ro")
  [ -d "$HOME/.aws/sso" ]    && MOUNT_ARGS+=("-v" "$HOME/.aws/sso:/home/claude/.aws/sso:ro")
fi

# Terraform Cloud credentials file written by `terraform login` (and `tofu
# login` — OpenTofu reuses the same path for back-compat). Standard location
# on every platform is ~/.terraform.d/credentials.tfrc.json. Only
# app.terraform.io is in scope here; the file format supports other hosts
# but mounting them is intentional and out of scope. Gated on either --tfe
# or --tofu; combined `--tfe --tofu` produces a duplicate `-v src:dst:ro`
# which docker handles idempotently.
if [ "$WITH_TFE" = "1" ] || [ "$WITH_TOFU" = "1" ]; then
  [ -f "$HOME/.terraform.d/credentials.tfrc.json" ] \
    && MOUNT_ARGS+=("-v" "$HOME/.terraform.d/credentials.tfrc.json:/home/claude/.terraform.d/credentials.tfrc.json:ro")
fi

# OpenTofu CLI config file. Distinct from ~/.terraformrc — holds tofu-specific
# blocks (provider mirrors, plugin cache, dev_overrides). Not credentials, so
# no tmpfs leak guard is applied for /home/claude/.tofurc when --tofu is unset;
# residual config from a prior --tofu session via claude-code-root is
# documented in the threat model.
if [ "$WITH_TOFU" = "1" ]; then
  [ -f "$HOME/.tofurc" ] && MOUNT_ARGS+=("-v" "$HOME/.tofurc:/home/claude/.tofurc:ro")
fi

# ── Persistent config file ────────────────────────────────────────────────
# run.sh reads its CLAUDE_DOCKER_* settings — notably the *_OP_REF 1Password
# pointers — from the environment. Persisting an env var normally means an
# `export` in a shell rc (~/.bashrc), which only *new* interactive shells
# re-read, so a long-lived, reused console launches with stale/empty values
# (the "op-ref was set on the host but the container saw nothing" trap). Load
# them instead from an optional env file that doesn't depend on shell-startup
# timing. An op:// reference is a pointer, not a secret, so it is safe on disk.
#
# Format: `KEY=value`, one per line (a leading `export ` is tolerated, as is one
# layer of surrounding quotes). No shell expansion is performed — values are
# taken literally and a line whose first non-blank char is `#` is a comment. A
# value already present in the launching environment wins, so an explicit
# one-off `export FOO=... ; claude-docker ...` still overrides the file.
# Relocate the file with CLAUDE_DOCKER_ENV_FILE.
CD_ENV_FILE="${CLAUDE_DOCKER_ENV_FILE:-${XDG_CONFIG_HOME:-$HOME/.config}/claude-docker/env}"
if [ -r "$CD_ENV_FILE" ]; then
  while IFS= read -r cd_line || [ -n "$cd_line" ]; do
    cd_line=${cd_line#"${cd_line%%[![:space:]]*}"}            # strip leading whitespace
    case $cd_line in
      ''|\#*)    continue ;;                                  # blank or comment line
      export\ *) cd_line=${cd_line#export }
                 cd_line=${cd_line#"${cd_line%%[![:space:]]*}"} ;;
    esac
    cd_key=${cd_line%%=*}
    case $cd_key in
      "$cd_line"|''|*[!A-Za-z0-9_]*) continue ;;              # no '=', empty, or non-identifier key
      # A launcher picks a box's ADO profile; one line here would quietly turn
      # every default --ado box (cd-ct, cd-ws13) into a profile box.
      CLAUDE_DOCKER_ADO_PROFILE|CLAUDE_DOCKER_ADO_LABEL) continue ;;
      # Same for GitHub: the file must never turn a --gh box into a profile box.
      CLAUDE_DOCKER_GITHUB_PROFILE) continue ;;
    esac
    if [ -n "${!cd_key:-}" ]; then continue; fi               # env wins over the file
    cd_val=${cd_line#*=}
    case $cd_val in                                           # drop one layer of matching quotes
      \"*\") cd_val=${cd_val#\"}; cd_val=${cd_val%\"} ;;
      \'*\') cd_val=${cd_val#\'}; cd_val=${cd_val%\'} ;;
    esac
    export "$cd_key=$cd_val"
  done < "$CD_ENV_FILE"
  unset cd_line cd_key cd_val
fi

# The image this box runs: the base plus its resolved features, built on a
# miss (lib/features.sh). After the env file, before any op read: a build
# gets no credential, and a failed one should not cost a 1Password prompt.
# The state key is the venv key: the dev-root path of the first workspace.
features_compose "$SELF_DIR/features" "$IMAGE" "$venv_key" "$FEATURES_RESOLVED" || exit 1
IMAGE=$FEATURES_IMAGE
ENV_ARGS+=("-e" "CLAUDE_DOCKER_FEATURES=${FEATURES_HELD// /,}"
           "-e" "CLAUDE_DOCKER_FEATURE_CATALOG=$(features_catalog "$SELF_DIR/features" | tr ' ' ',')")

# The box runs in the host's time zone, or CLAUDE_DOCKER_TZ (lib/timezone.sh,
# spec 0027). After the env file, so the override can live there.
. "$SELF_DIR/lib/timezone.sh"
ENV_ARGS+=("-e" "TZ=$(host_tz)")

# --brain-notion's database id is not a secret and has no 1Password path, so a
# missing one is a config gap, not a failed read: say so here, before any op
# call. Warn and drop the flag rather than abort (spec 0004 REQ-3): cd-brain
# always passes it, and the Notion probe is one test, not the box's purpose.
if [ "$WITH_BRAIN_NOTION" = "1" ] && [ -z "${BRAIN_NOTION_TEST_DATABASE_ID:-}" ]; then
  echo "claude-docker: --brain-notion skipped: BRAIN_NOTION_TEST_DATABASE_ID (not a secret) is not set; add it to $CD_ENV_FILE" >&2
  WITH_BRAIN_NOTION=0
fi

# Named ADO profile (lib/ado-profile.sh). Resolved before ENV_VARS and before
# any op call: it drops a host AZURE_DEVOPS_EXT_PAT before the forwarding loop
# can pick it up, and a bad profile never reaches 1Password.
# shellcheck source=lib/ado-profile.sh
. "$SELF_DIR/lib/ado-profile.sh"
ADO_PROFILE="" ADO_OP_REF_VAR="" ADO_OP_REF=""
if [ "$WITH_ADO" = "1" ] || [ "$WITH_ADO_ADMIN" = "1" ]; then
  ado_profile_resolve || exit 1
fi
# Named GitHub profile (lib/gh-profile.sh), resolved here for the same
# reasons: it drops a host GH_TOKEN/GITHUB_TOKEN (shell or env file) and
# swaps in the profile's op-ref before anything forwards or reads them.
# shellcheck source=lib/gh-profile.sh
. "$SELF_DIR/lib/gh-profile.sh"
gh_profile_resolve || exit 1

ENV_VARS=()
[ "$WITH_GH" = "1" ]   && ENV_VARS+=(GH_TOKEN GITHUB_TOKEN)
[ "$WITH_GLAB" = "1" ] && ENV_VARS+=(GITLAB_TOKEN GITLAB_HOST)
# --aws forwards NO ambient AWS_* on purpose (see the static-credential block
# below): an ambient static key outranks AWS_PROFILE and a forwarded
# AWS_REGION overrides every profile's region, so both would sabotage explicit
# per-tenant --profile/--region selection. SSO identities come from the mounted
# ~/.aws/config; static keys become a named profile via entrypoint.sh.
if [ "$WITH_TFE" = "1" ] || [ "$WITH_TOFU" = "1" ]; then
  ENV_VARS+=(TF_TOKEN_app_terraform_io)
fi
[ "$WITH_ADO" = "1" ] && ENV_VARS+=(AZURE_DEVOPS_EXT_PAT)
# A second, separately-scoped PAT under its own name rather than a swap of
# AZURE_DEVOPS_EXT_PAT: the entrypoint's git credential helper and `az devops`
# keep using the everyday token, and only a call that names this one on
# purpose gets admin rights.
[ "$WITH_ADO_ADMIN" = "1" ] && ENV_VARS+=(AZURE_DEVOPS_ADMIN_PAT)
# JIRA_USER_EMAIL + JIRA_BASE_URL are non-secret (email + site URL); only
# JIRA_API_TOKEN is a secret. All three are forwarded as a unit because
# the in-container Jira REST scripts need all three to function (Basic
# auth pairs the email with the token; the URL routes the request).
[ "$WITH_JIRA" = "1" ] && ENV_VARS+=(JIRA_USER_EMAIL JIRA_BASE_URL JIRA_API_TOKEN)
# Only the PAT is a secret: a Supabase project ref is public (it is the
# hostname in https://<ref>.supabase.co) and belongs in the MCP server's
# --project-ref argument, not in a forwarded env var.
[ "$WITH_SUPABASE" = "1" ] && ENV_VARS+=(SUPABASE_ACCESS_TOKEN)
# Only the API token is a secret: an account ID is an opaque public identifier
# that already appears in wrangler.toml and every dashboard URL. It rides along
# because wrangler needs it to disambiguate when the token spans more than one
# account; unset on the host simply means nothing is forwarded.
[ "$WITH_CLOUDFLARE" = "1" ] && ENV_VARS+=(CLOUDFLARE_API_TOKEN CLOUDFLARE_ACCOUNT_ID)
# One variable, and all of it secret: an OpenRouter key is a bearer token with
# no non-secret companion to forward beside it — the account, the model
# allowlist and the spending cap are all attributes of the key itself. That is
# also why the cap is the containment mechanism here; see the read block below.
[ "$WITH_OPENROUTER" = "1" ] && ENV_VARS+=(OPENROUTER_API_KEY)
# Only the token is a secret: SONAR_HOST_URL is a public endpoint, and unset
# simply means the caller targets https://sonarcloud.io. It rides along so the
# same flag can point at a self-hosted SonarQube. There is no narrower scope to
# forward beside the token — a SonarCloud user token carries whatever its
# minting account can see, organisation-wide.
[ "$WITH_SONAR" = "1" ] && ENV_VARS+=(SONAR_TOKEN SONAR_HOST_URL)
# CIS_API_KEY feeds the cis-local MCP server, whose user-scope entry in
# ~/.claude.json references "${CIS_API_KEY}" instead of holding the key.
[ "$WITH_CIS" = "1" ] && ENV_VARS+=(CIS_API_KEY)
# One variable, and all of it secret: a Postgres DSN carries user, password,
# host and database in a single string. Nothing is split out — the test suite
# hands the value straight to its driver, so any host-side decomposition would
# be a second representation to keep in sync.
[ "$WITH_MEPDB" = "1" ] && ENV_VARS+=(POSTGRES_TEST_URL)
# Same reasoning, Brain's suite: its own variable name rather than a second
# POSTGRES_TEST_URL, so --mepdb and --braindb on one launch cannot collide.
[ "$WITH_BRAINDB" = "1" ] && ENV_VARS+=(BRAIN_TEST_DSN)
# A Cloudflare Access service token is an id/secret pair, and both headers are
# required, so both vars travel. The id is not secret on its own but lives in
# the same 1Password item. entrypoint.sh turns them into the "brain" MCP entry.
[ "$WITH_BRAIN" = "1" ] && ENV_VARS+=(BRAIN_CF_ACCESS_CLIENT_ID BRAIN_CF_ACCESS_CLIENT_SECRET)
# Brain's Notion mirror probe (laslo/brain 0009): the integration token and the
# scratch database it may write to. The id is not secret; checked above.
[ "$WITH_BRAIN_NOTION" = "1" ] && ENV_VARS+=(BRAIN_NOTION_TOKEN BRAIN_NOTION_TEST_DATABASE_ID)
# Six variables, two of them secret: the account passwords. The emails are not
# secret but come from 1Password anyway (see the read block below) — the login
# items already hold them, so one source per account beats two. The connection
# pair is forwarded from the host env file and never read from 1Password:
# SUPABASE_URL is a public hostname and the anon key ships inside the deployed
# web bundle, so treating either as a secret would be theatre.
if [ "$WITH_RR_E2E" = "1" ]; then
  ENV_VARS+=(SUPABASE_URL SUPABASE_ANON_KEY E2E_EMAIL E2E_PASSWORD E2E2_EMAIL E2E2_PASSWORD)
fi
# One variable, and all of it secret. The project is implied by the token
# itself (Hetzner tokens are per-project), so there is no companion to forward.
[ "$WITH_HETZNER_INFRA" = "1" ] && ENV_VARS+=(HCLOUD_TOKEN)
# Guarded: bash 3.2 under `set -u` errors on empty-array expansion.
if [ "${#ENV_VARS[@]}" -gt 0 ]; then
  for v in "${ENV_VARS[@]}"; do
    [ -n "${!v:-}" ] && ENV_ARGS+=("-e" "$v")
  done
fi
# Enumerate authenticated GitHub hosts from the gh config file so the container
# entrypoint can install a per-host git credential helper for each.
# Parsing is best-effort: on missing/unreadable/unparseable config, output
# is empty and the entrypoint falls back to the canonical public host. The
# config dirs may also be unreadable from inside the container (uid 0 + no
# CAP_DAC_OVERRIDE vs uid 1000 mode 0700 dirs), which is why we parse on
# the host where the user owns the files.
#
# gh: ~/.config/gh/hosts.yml — hostnames are top-level keys. Require at
# least one dot in the key (every real GH host has one) so a future
# unrelated top-level key doesn't get treated as a host.
_extract_gh_hosts() {
  local cfg="$HOME/.config/gh/hosts.yml"
  [ -r "$cfg" ] || return 0
  awk '/^[A-Za-z0-9][A-Za-z0-9.-]*\.[A-Za-z0-9-]+:[[:space:]]*$/ { sub(":[[:space:]]*$", ""); print }' "$cfg" \
    | paste -sd, -
}

# Compute host lists once per flag — reused for both the token fallback
# below and CLAUDE_DOCKER_*_HOSTS forwarding to the entrypoint. GitHub honors
# a pre-set CLAUDE_DOCKER_GITHUB_HOSTS as an override of the gh-config parse.
# GitLab takes its host list ONLY from CLAUDE_DOCKER_GITLAB_HOSTS (the SBP
# launchers set it); the host glab config is deliberately not parsed, because
# copying every host from it offered the SBP token to gitlab.com (401). Unset,
# the entrypoint defaults to gitlab.com.
gh_hosts=""
glab_hosts=""
if [ "$WITH_GH" = "1" ]; then
  gh_hosts="${CLAUDE_DOCKER_GITHUB_HOSTS:-$(_extract_gh_hosts || true)}"
fi
if [ "$WITH_GLAB" = "1" ]; then
  glab_hosts="${CLAUDE_DOCKER_GITLAB_HOSTS:-}"
fi

# --gh CLI fallback: if neither GH_TOKEN nor GITHUB_TOKEN was forwarded, walk
# enumerated GitHub hosts (or default github.com) and call
# `gh auth token --hostname <host>` until one returns a token. Users
# authenticated only against a GH Enterprise host (not github.com) would
# otherwise get an empty token from plain `gh auth token` (which defaults
# to github.com) and silently lose the auto-injection. This step is quiet
# when gh is absent or not logged into any enumerated host; if --gh then
# ends up with no token, the credential post-condition gate aborts the launch.
# Skipped when
# CLAUDE_DOCKER_GITHUB_OP_REF is set so 1Password stays the single source of
# truth (the op-ref block below supplies the token instead of a stray login).
if [ "$WITH_GH" = "1" ] && [ -z "${GH_TOKEN:-}" ] && [ -z "${GITHUB_TOKEN:-}" ] \
   && [ -z "${CLAUDE_DOCKER_GITHUB_OP_REF:-}" ]; then
  if command -v gh >/dev/null 2>&1; then
    candidates="${gh_hosts:-github.com}"
    old_ifs=$IFS; IFS=','
    for host in $candidates; do
      [ -n "$host" ] || continue
      gh_token=$(gh auth token --hostname "$host" 2>/dev/null || true)
      if [ -n "$gh_token" ]; then
        GH_TOKEN="$gh_token"
        export GH_TOKEN
        ENV_ARGS+=("-e" "GH_TOKEN")
        break
      fi
    done
    IFS=$old_ifs
  fi
fi

# GitLab token has NO on-disk fallback (by design). Unlike --gh, which still
# falls back to `gh auth token`, --glab derives GITLAB_TOKEN only from the host
# env var or the CLAUDE_DOCKER_GITLAB_OP_REF op-ref block below. The old
# glab-config parser was removed deliberately: it let a stale on-disk glab
# login silently supply a token, defeating "1Password is the source of truth".
# With it gone, --glab without an op-ref (or explicit GITLAB_TOKEN) has no
# GitLab auth, which forces minting a proper 1Password-backed token.

# Hard-timeout + error-surfacing wrapper around `op read`. Without the timeout,
# a 1Password/network outage makes each read hang until the TCP connect times
# out; across the up-to-6 sequential reads below (4 for --aws, 1 each for
# --ado/--jira) that silently added minutes to startup and dropped the creds
# with no message (the original `2>/dev/null || true` swallowed the failure).
# Each read is capped at CLAUDE_DOCKER_OP_TIMEOUT seconds (default 15).
#
# Capping alone wasn't enough: `2>/dev/null` still hid every non-timeout
# failure, so a revoked/expired service-account token dropped some creds in
# total silence while others tripped the cap (op retries a rejected credential
# before giving up) and got reported as a network problem. op's own stderr is
# now relayed on any non-zero exit, which is the only thing that names the
# actual cause (e.g. "(403) Forbidden" => token rejected, not unreachable).
# Returns empty + non-zero so callers' existing non-empty checks no-op the
# fallback exactly as before. `timeout` is coreutils (gtimeout on macOS via
# brew); when neither is present we fall back to a plain read so behaviour is
# unchanged on hosts without it.
OP_READ_TIMEOUT="${CLAUDE_DOCKER_OP_TIMEOUT:-15}"
if command -v timeout >/dev/null 2>&1; then OP_TIMEOUT_BIN=timeout
elif command -v gtimeout >/dev/null 2>&1; then OP_TIMEOUT_BIN=gtimeout
else OP_TIMEOUT_BIN=""; fi
# Every failed op_read appends its op:// ref here, one per line. A file rather
# than a variable because each call site runs op_read inside a $(...) subshell,
# which cannot write back to the parent. The gate just before `docker run`
# turns a non-empty file into a hard abort: see the comment there for why a
# warning alone was not enough.
OP_FAIL_LOG="${TMPDIR:-/tmp}/claude-docker-op-failed.$$"
rm -f "$OP_FAIL_LOG"

# $2 = "optional" for a field an item may simply not have (--aws's
# session_token / region). A non-timeout failure there is reported in one
# line and NOT logged to OP_FAIL_LOG, since "field absent" is the normal
# case and op's exit code doesn't separate it from other errors. A timeout
# still logs: an unreachable 1Password says nothing about the field, and the
# required reads beside it fail the same way.
op_read() {
  # Preflight below found the token unusable — skip the read entirely rather
  # than emit an identical failure for every ref.
  if [ "${OP_PREFLIGHT_OK:-1}" != "1" ]; then return 1; fi
  op_out=""; op_rc=0; op_err=""
  # op's stderr has to land in a file, not a variable: op_read's stdout is
  # already captured by the caller's $(...), so 2>&1 would corrupt the secret.
  op_errf="${TMPDIR:-/tmp}/claude-docker-op-err.$$"
  if [ -n "$OP_TIMEOUT_BIN" ]; then
    op_out=$("$OP_TIMEOUT_BIN" "$OP_READ_TIMEOUT" op read "$1" 2>"$op_errf"); op_rc=$?
  else
    op_out=$(op read "$1" 2>"$op_errf"); op_rc=$?
  fi
  # Each call site runs op_read in a $(...) subshell, so a shared "warn once"
  # flag wouldn't survive back to the parent — warn per failed read instead,
  # naming the ref so the line stays useful. The ref is an op:// path, not the
  # secret, so it's safe to print; op's error text names the ref too, never the
  # value. 124 = timeout tripped, which after the change above can mean either
  # a real outage or op retrying against a credential the server rejects — so
  # the message no longer asserts a cause.
  if [ "$op_rc" -ne 0 ]; then
    op_err=$(tail -3 "$op_errf" 2>/dev/null | tr -d '\r')
    rm -f "$op_errf"
    if [ "${2:-}" = "optional" ] && [ "$op_rc" -ne 124 ]; then
      echo "claude-docker: optional '$1' not read (op exit $op_rc); not forwarding it." >&2
      [ -n "$op_err" ] && echo "claude-docker:   op: $op_err" >&2
      return 1
    fi
    if [ "$op_rc" -eq 124 ]; then
      echo "claude-docker: 'op read $1' got no answer within ${OP_READ_TIMEOUT}s — 1Password slow/unreachable (check VPN / WSL2 egress), or op is retrying a credential the server rejected; skipping this credential." >&2
    else
      echo "claude-docker: 'op read $1' failed (op exit $op_rc); skipping this credential." >&2
      [ -n "$op_err" ] && echo "claude-docker:   op: $op_err" >&2
      echo "claude-docker:   hint: run 'op whoami' — a (403) here means the service-account token is expired/revoked, not a network fault." >&2
    fi
    printf '%s\n' "$1" >> "$OP_FAIL_LOG"
    return 1
  fi
  rm -f "$op_errf"
  printf '%s' "$op_out"
  return 0
}

# --mepdb's op-ref, resolved once so the preflight below and the read block
# further down agree on one value. Like --rr-e2e's and --hetzner-infra's, this
# ref has a default: the flag names one specific database (the myEntryPoint brain test
# Postgres) rather than a class of service, so there is no per-user choice to
# configure and requiring the env var would only be ceremony. `${VAR-default}`
# without the colon is deliberate — exporting CLAUDE_DOCKER_MEPDB_OP_REF="" then
# turns the 1Password path off entirely, matching how an unset ref disables it
# for --gh/--glab/--ado/--jira/--supabase/--cloudflare/--openrouter/--sonar/--cis.
MEPDB_OP_REF="${CLAUDE_DOCKER_MEPDB_OP_REF-op://claude-docker/brain-test-postgres/dsn}"

# --braindb's op-ref: defaulted for the same reason as --mepdb's, one database
# (laslo_brain_test). The laslo- prefix, here and on the database and role, is
# because myEntryPoint already owns brain-test-postgres and a brain_test
# database on the same instance, whose fixtures drop every table.
BRAINDB_OP_REF="${CLAUDE_DOCKER_BRAINDB_OP_REF-op://claude-docker/laslo-brain-test-postgres/dsn}"

# --brain's op-refs: defaulted because every launcher turns --brain on, so a
# required env var would have to be set on every host. The item is a copy of
# the Access service token kept in vault brain; the box service account reads
# claude-docker only and must never be granted brain (it holds Brain's DB
# password and tunnel token).
BRAIN_CF_ID_OP_REF="${CLAUDE_DOCKER_BRAIN_CF_ID_OP_REF-op://claude-docker/brain-cf-access/username}"
BRAIN_CF_SECRET_OP_REF="${CLAUDE_DOCKER_BRAIN_CF_SECRET_OP_REF-op://claude-docker/brain-cf-access/credential}"
# --brain-notion's token: a copy in vault claude-docker, for the same reason.
BRAIN_NOTION_OP_REF="${CLAUDE_DOCKER_BRAIN_NOTION_OP_REF-op://claude-docker/brain-notion-token/credential}"

# --rr-e2e's op-refs. These name an *item*, not a field, because two fields are
# read from each (username + password) and per-field vars would be four
# settings to keep consistent for what is really two accounts. Hence the
# _OP_ITEM suffix instead of the _OP_REF every other flag uses: the difference
# in shape is worth marking, so a "$ref/password" further down does not read as
# a typo. Defaulted for the same reason as --mepdb's — the flag names one
# project's two fixed accounts rather than a class of service — and, like it,
# with ${VAR-default} so exporting "" turns that account's 1Password path off.
RR_E2E_OP_ITEM="${CLAUDE_DOCKER_RR_E2E_OP_ITEM-op://claude-docker/RingRecipe e2e account}"
RR_E2E2_OP_ITEM="${CLAUDE_DOCKER_RR_E2E2_OP_ITEM-op://claude-docker/RingRecipe e2e2 account}"

# --hetzner-infra's op-ref and the service-account token it is read with.
# Defaulted like --mepdb's: the flag names one Hetzner project (myEntryPoint's
# `mep`), not a class of service.
#
# The ref deliberately lives OUTSIDE the claude-docker vault. That vault holds
# only secrets that are cheap to rotate and reach disposable resources, and a
# Read & Write Hetzner token is neither: it can delete the live server together
# with its backups. So it sits in its own vault, readable only by a second
# service account, and the everyday OP_SERVICE_ACCOUNT_TOKEN — which every
# launch holds — cannot reach it. The second token is read from a pointer file
# (0600, beside the everyday one), never from an rc export, and is set only in
# the subshell that performs this one read. Setting the file var to "" falls
# back to the everyday account, for a setup that grants it the infra vault
# after all; setting the ref to "" switches the 1Password path off.
HETZNER_OP_REF="${CLAUDE_DOCKER_HETZNER_OP_REF-op://claude-docker-infra/hcloud-mep/token}"
HETZNER_OP_TOKEN_FILE="${CLAUDE_DOCKER_HETZNER_OP_TOKEN_FILE-${XDG_CONFIG_HOME:-$HOME/.config}/op/infra-service-account-token}"

# Preflight: one `op whoami` before any credential read below. Two reasons.
# (1) A rejected service-account token otherwise surfaces as up to 7 separate
# per-ref failures *after* startup has begun, and because op_read returns empty
# rather than fatal, the container still comes up with credentials silently
# missing — the failure then lands deep inside a Claude session instead of at
# the door. (2) `op whoami` separates the two causes that need different fixes:
# a (403) means the token is expired/revoked/deleted (mint a new one), while a
# timeout means 1Password is slow or unreachable (VPN / WSL2 egress). Neither is
# inferable from a per-field read failure.
#
# No proactive "expires in N days" warning is possible here: the op CLI cannot
# report a token's expiry — `op whoami` returns no expiry field and
# `op service-account` exposes only create/ratelimit — so failing loudly at
# launch is the earliest signal available.
#
# The conditions below mirror each credential block's own guard exactly (flag
# set AND its direct env var empty AND its op-ref configured), so the preflight
# never runs when no block would have called op_read anyway — creds already in
# the host env, or e.g. --glab with no CLAUDE_DOCKER_GITLAB_OP_REF.
OP_PREFLIGHT_OK=1
op_needed=0
op_needed_for=""
op_bin_needed_for=""
# Deliberately NOT gated on `command -v op`: with op absent, every credential
# block below skips in total silence (each carries its own `if command -v op`)
# and the container comes up with nothing injected and nothing said. Survey
# what op would have been needed for first, then treat a missing binary
# exactly like a failed preflight.
{
  if [ "$WITH_AWS" = "1" ] && [ -z "${AWS_ACCESS_KEY_ID:-}" ] \
     && [ -n "${CLAUDE_DOCKER_AWS_OP_REF:-}" ]; then
    op_needed=1; op_needed_for="$op_needed_for --aws"
  fi
  if [ "$WITH_GH" = "1" ] && [ -z "${GH_TOKEN:-}" ] && [ -z "${GITHUB_TOKEN:-}" ] \
     && [ -n "${CLAUDE_DOCKER_GITHUB_OP_REF:-}" ]; then
    op_needed=1; op_needed_for="$op_needed_for --gh"
  fi
  if [ "$WITH_GLAB" = "1" ] && [ -z "${GITLAB_TOKEN:-}" ] \
     && [ -n "${CLAUDE_DOCKER_GITLAB_OP_REF:-}" ]; then
    op_needed=1; op_needed_for="$op_needed_for --glab"
  fi
  if [ "$WITH_ADO" = "1" ] && [ -z "${AZURE_DEVOPS_EXT_PAT:-}" ] \
     && [ -n "$ADO_OP_REF" ]; then
    op_needed=1; op_needed_for="$op_needed_for --ado"
  fi
  if [ "$WITH_ADO_ADMIN" = "1" ] && [ -z "${AZURE_DEVOPS_ADMIN_PAT:-}" ]      && [ -n "${CLAUDE_DOCKER_ADO_ADMIN_OP_REF:-}" ]; then
    op_needed=1; op_needed_for="$op_needed_for --ado-admin"
  fi
  if [ "$WITH_JIRA" = "1" ] && [ -z "${JIRA_API_TOKEN:-}" ] \
     && [ -n "${CLAUDE_DOCKER_JIRA_OP_REF:-}" ]; then
    op_needed=1; op_needed_for="$op_needed_for --jira"
  fi
  if [ "$WITH_SUPABASE" = "1" ] && [ -z "${SUPABASE_ACCESS_TOKEN:-}" ] \
     && [ -n "${CLAUDE_DOCKER_SUPABASE_OP_REF:-}" ]; then
    op_needed=1; op_needed_for="$op_needed_for --supabase"
  fi
  if [ "$WITH_CLOUDFLARE" = "1" ] && [ -z "${CLOUDFLARE_API_TOKEN:-}" ] \
     && [ -n "${CLAUDE_DOCKER_CLOUDFLARE_OP_REF:-}" ]; then
    op_needed=1; op_needed_for="$op_needed_for --cloudflare"
  fi
  if [ "$WITH_OPENROUTER" = "1" ] && [ -z "${OPENROUTER_API_KEY:-}" ] \
     && [ -n "${CLAUDE_DOCKER_OPENROUTER_OP_REF:-}" ]; then
    op_needed=1; op_needed_for="$op_needed_for --openrouter"
  fi
  if [ "$WITH_SONAR" = "1" ] && [ -z "${SONAR_TOKEN:-}" ] \
     && [ -n "${CLAUDE_DOCKER_SONAR_OP_REF:-}" ]; then
    op_needed=1; op_needed_for="$op_needed_for --sonar"
  fi
  if [ "$WITH_CIS" = "1" ] && [ -z "${CIS_API_KEY:-}" ] \
     && [ -n "${CLAUDE_DOCKER_CIS_OP_REF:-}" ]; then
    op_needed=1; op_needed_for="$op_needed_for --cis"
  fi
  if [ "$WITH_MEPDB" = "1" ] && [ -z "${POSTGRES_TEST_URL:-}" ] \
     && [ -n "$MEPDB_OP_REF" ]; then
    op_needed=1; op_needed_for="$op_needed_for --mepdb"
  fi
  if [ "$WITH_BRAINDB" = "1" ] && [ -z "${BRAIN_TEST_DSN:-}" ] \
     && [ -n "$BRAINDB_OP_REF" ]; then
    op_needed=1; op_needed_for="$op_needed_for --braindb"
  fi
  if [ "$WITH_BRAIN" = "1" ] \
     && { { [ -z "${BRAIN_CF_ACCESS_CLIENT_ID:-}" ] && [ -n "$BRAIN_CF_ID_OP_REF" ]; } \
       || { [ -z "${BRAIN_CF_ACCESS_CLIENT_SECRET:-}" ] && [ -n "$BRAIN_CF_SECRET_OP_REF" ]; }; }; then
    op_needed=1; op_needed_for="$op_needed_for --brain"
  fi
  if [ "$WITH_BRAIN_NOTION" = "1" ] && [ -z "${BRAIN_NOTION_TOKEN:-}" ] \
     && [ -n "$BRAIN_NOTION_OP_REF" ]; then
    op_needed=1; op_needed_for="$op_needed_for --brain-notion"
  fi
  # Each account is paired with its own ref so the preflight still runs when
  # only one of the two needs a read (E2E_PASSWORD pre-set on the host, E2E2's
  # not). Gated on the passwords: they are the fields nothing but 1Password has.
  if [ "$WITH_RR_E2E" = "1" ] \
     && { { [ -z "${E2E_PASSWORD:-}" ] && [ -n "$RR_E2E_OP_ITEM" ]; } \
       || { [ -z "${E2E2_PASSWORD:-}" ] && [ -n "$RR_E2E2_OP_ITEM" ]; }; }; then
    op_needed=1; op_needed_for="$op_needed_for --rr-e2e"
  fi
  # --hetzner-infra with its own service account needs the op binary but not
  # the everyday token, so it joins the missing-binary check only: putting it
  # in op_needed would let a dead everyday token abort an infra-only launch
  # through a `op whoami` that says nothing about the account it will use.
  # Its own token is validated by the read itself, whose failure aborts too.
  if [ "$WITH_HETZNER_INFRA" = "1" ] && [ -z "${HCLOUD_TOKEN:-}" ] \
     && [ -n "$HETZNER_OP_REF" ]; then
    if [ -n "$HETZNER_OP_TOKEN_FILE" ]; then
      op_bin_needed_for="$op_bin_needed_for --hetzner-infra"
    else
      op_needed=1; op_needed_for="$op_needed_for --hetzner-infra"
    fi
  fi
}
# op missing while a flag needs it. Nothing below would say a word, so say it
# here, with the same verdict and the same escape hatch as a failed preflight.
if { [ "$op_needed" = "1" ] || [ -n "$op_bin_needed_for" ]; } \
   && ! command -v op >/dev/null 2>&1; then
  echo "claude-docker: the 1Password CLI ('op') is not on PATH — credentials for${op_needed_for}${op_bin_needed_for} cannot be resolved." >&2
  if [ "${CLAUDE_DOCKER_OP_OPTIONAL:-0}" = "1" ]; then
    echo "claude-docker:   CLAUDE_DOCKER_OP_OPTIONAL=1 set — launching anyway; the flags above will have no credentials." >&2
  else
    echo "claude-docker:   Aborting before launch. Install the 1Password CLI, or re-run with CLAUDE_DOCKER_OP_OPTIONAL=1 to start without these credentials." >&2
    exit 1
  fi
fi
if [ "$op_needed" = "1" ] && command -v op >/dev/null 2>&1; then
  op_pf_errf="${TMPDIR:-/tmp}/claude-docker-op-preflight.$$"
  # `if cmd; then rc=0; else rc=$?; fi` rather than `cmd; rc=$?`: under the
  # `set -e` at the top of this file the bare form would abort the launcher
  # before the diagnostics below could run.
  if [ -n "$OP_TIMEOUT_BIN" ]; then
    if "$OP_TIMEOUT_BIN" "$OP_READ_TIMEOUT" op whoami >/dev/null 2>"$op_pf_errf"; then op_pf_rc=0; else op_pf_rc=$?; fi
  else
    if op whoami >/dev/null 2>"$op_pf_errf"; then op_pf_rc=0; else op_pf_rc=$?; fi
  fi
  if [ "$op_pf_rc" -ne 0 ]; then
    op_pf_err=$(tail -2 "$op_pf_errf" 2>/dev/null | tr -d '\r' || true)
    # Suppresses the per-ref reads below (op_read checks this): with the token
    # unusable each would fail identically, burying one actionable line under a
    # wall of duplicates.
    OP_PREFLIGHT_OK=0
    echo "claude-docker: 1Password preflight FAILED — credentials for${op_needed_for} are unavailable." >&2
    if [ "$op_pf_rc" -eq 124 ]; then
      echo "claude-docker:   'op whoami' gave no answer within ${OP_READ_TIMEOUT}s — 1Password slow or unreachable (check VPN / WSL2 egress)." >&2
    else
      case "$op_pf_err" in
        *403*|*orbidden*)
          echo "claude-docker:   'op whoami' returned (403) Forbidden — the service-account token is expired, revoked, or its service account was deleted." >&2
          echo "claude-docker:   Fix: mint a new token (1Password > Developer > Service Accounts; grant read on the vault holding your op:// refs)," >&2
          echo "claude-docker:   then replace OP_SERVICE_ACCOUNT_TOKEN in your shell rc and start a new shell." >&2
          ;;
        *)
          echo "claude-docker:   'op whoami' failed (op exit $op_pf_rc)." >&2
          if [ -n "$op_pf_err" ]; then echo "claude-docker:   op: $op_pf_err" >&2; fi
          ;;
      esac
    fi
    if [ "${CLAUDE_DOCKER_OP_OPTIONAL:-0}" = "1" ]; then
      echo "claude-docker:   CLAUDE_DOCKER_OP_OPTIONAL=1 set — launching anyway; the flags above will have no credentials." >&2
    else
      echo "claude-docker:   Aborting before launch. Re-run with CLAUDE_DOCKER_OP_OPTIONAL=1 to start without these credentials." >&2
      rm -f "$op_pf_errf"
      exit 1
    fi
  fi
  rm -f "$op_pf_errf"
fi
# --- end 1Password preflight ---

# --aws static credentials → NAMED profile (never ambient env). Static IAM
# keys can arrive two ways:
#   1. host environment — AWS_ACCESS_KEY_ID / _SECRET_ACCESS_KEY /
#      _SESSION_TOKEN already exported in the launching shell (e.g. from
#      `aws configure export-credentials`); or
#   2. 1Password — when none are set on the host AND CLAUDE_DOCKER_AWS_OP_REF
#      points at a 1P item (e.g. "op://claude-docker/aegon-aws") whose fields
#      are access_key_id / secret_access_key (required) and session_token /
#      region (optional). A trailing "/" on the ref is tolerated.
# Either way we do NOT forward them as AWS_ACCESS_KEY_ID/etc.: that ambient
# identity outranks AWS_PROFILE and shadows the mounted SSO profile (the exact
# "ASR command silently hit Aegon" bug). Instead we pass them under
# CLAUDE_DOCKER_AWS_STATIC_* transport vars and entrypoint.sh writes them to
# ~/.aws/credentials under a named profile (CLAUDE_DOCKER_AWS_STATIC_PROFILE,
# default "aegon"). A failed read of a required field aborts the launch via
# OP_FAIL_LOG; an absent optional field is just not forwarded.
if [ "$WITH_AWS" = "1" ]; then
  aws_akid="${AWS_ACCESS_KEY_ID:-}"
  aws_sak="${AWS_SECRET_ACCESS_KEY:-}"
  aws_st="${AWS_SESSION_TOKEN:-}"
  aws_reg="${AWS_REGION:-}"
  if [ -z "$aws_akid" ] && [ -n "${CLAUDE_DOCKER_AWS_OP_REF:-}" ] \
     && command -v op >/dev/null 2>&1; then
    aws_ref="${CLAUDE_DOCKER_AWS_OP_REF%/}"
    aws_akid=$(op_read "$aws_ref/access_key_id" || true)
    aws_sak=$(op_read "$aws_ref/secret_access_key" || true)
    aws_st=$(op_read "$aws_ref/session_token" optional || true)
    [ -z "$aws_reg" ] && aws_reg=$(op_read "$aws_ref/region" optional || true)
  fi
  if [ -n "$aws_akid" ] && [ -n "$aws_sak" ]; then
    CLAUDE_DOCKER_AWS_STATIC_PROFILE="${CLAUDE_DOCKER_AWS_STATIC_PROFILE:-aegon}"
    CLAUDE_DOCKER_AWS_STATIC_KEY_ID="$aws_akid"
    CLAUDE_DOCKER_AWS_STATIC_SECRET="$aws_sak"
    export CLAUDE_DOCKER_AWS_STATIC_PROFILE CLAUDE_DOCKER_AWS_STATIC_KEY_ID CLAUDE_DOCKER_AWS_STATIC_SECRET
    ENV_ARGS+=("-e" "CLAUDE_DOCKER_AWS_STATIC_PROFILE" "-e" "CLAUDE_DOCKER_AWS_STATIC_KEY_ID" "-e" "CLAUDE_DOCKER_AWS_STATIC_SECRET")
    if [ -n "$aws_st" ]; then
      CLAUDE_DOCKER_AWS_STATIC_TOKEN="$aws_st"
      export CLAUDE_DOCKER_AWS_STATIC_TOKEN
      ENV_ARGS+=("-e" "CLAUDE_DOCKER_AWS_STATIC_TOKEN")
    fi
    if [ -n "$aws_reg" ]; then
      CLAUDE_DOCKER_AWS_STATIC_REGION="$aws_reg"
      export CLAUDE_DOCKER_AWS_STATIC_REGION
      ENV_ARGS+=("-e" "CLAUDE_DOCKER_AWS_STATIC_REGION")
    fi
  fi
fi

# --gh op-ref fallback: when neither GH_TOKEN nor GITHUB_TOKEN is set on the
# host, read the token from 1Password via `op read "$CLAUDE_DOCKER_GITHUB_OP_REF"`.
# Unlike the CLI fallback above (which reads a `gh` login), this makes
# 1Password the authoritative source — the CLI fallback is skipped when the
# ref is set, so a stray host `gh auth login` can't shadow it. e.g.
# CLAUDE_DOCKER_GITHUB_OP_REF="op://claude-docker/github-pat/credential".
# Fails closed: a failed op_read is logged to OP_FAIL_LOG, and the credential
# post-condition gate aborts the launch (CLAUDE_DOCKER_OP_OPTIONAL=1 overrides).
if [ "$WITH_GH" = "1" ] && [ -z "${GH_TOKEN:-}" ] && [ -z "${GITHUB_TOKEN:-}" ] \
   && [ -n "${CLAUDE_DOCKER_GITHUB_OP_REF:-}" ]; then
  if command -v op >/dev/null 2>&1; then
    gh_pat=$(op_read "$CLAUDE_DOCKER_GITHUB_OP_REF" || true)
    if [ -n "$gh_pat" ]; then
      GH_TOKEN="$gh_pat"
      export GH_TOKEN
      ENV_ARGS+=("-e" "GH_TOKEN")
    fi
  fi
fi

# --glab op-ref fallback: when GITLAB_TOKEN isn't set on the host, read it
# from 1Password via `op read "$CLAUDE_DOCKER_GITLAB_OP_REF"`. Same shape as
# the --gh op-ref above: 1Password is authoritative and the glab-config
# fallback is skipped when the ref is set. e.g.
# CLAUDE_DOCKER_GITLAB_OP_REF="op://claude-docker/gitlab-pat/credential".
# Fails closed, like the --gh op-ref above.
if [ "$WITH_GLAB" = "1" ] && [ -z "${GITLAB_TOKEN:-}" ] \
   && [ -n "${CLAUDE_DOCKER_GITLAB_OP_REF:-}" ]; then
  if command -v op >/dev/null 2>&1; then
    glab_pat=$(op_read "$CLAUDE_DOCKER_GITLAB_OP_REF" || true)
    if [ -n "$glab_pat" ]; then
      GITLAB_TOKEN="$glab_pat"
      export GITLAB_TOKEN
      ENV_ARGS+=("-e" "GITLAB_TOKEN")
    fi
  fi
fi

# --ado fallback: when AZURE_DEVOPS_EXT_PAT isn't pre-set on the host,
# read it from 1Password via `op read "$CLAUDE_DOCKER_ADO_OP_REF"`. Unlike
# the --gh/--glab fallbacks above, there's no CLI tool with a stable
# on-disk config to parse (ADO PATs typically live in a password manager,
# not in a tool config), so the source is opt-in via env var pointing at
# an op:// reference (e.g. CLAUDE_DOCKER_ADO_OP_REF="op://claude-docker/AzureDevOps PAT/credential").
# Under a named profile ADO_OP_REF is the profile's own ref, and the host PAT
# has already been dropped (lib/ado-profile.sh).
# Fails closed, like the --gh op-ref above.
if [ "$WITH_ADO" = "1" ] && [ -z "${AZURE_DEVOPS_EXT_PAT:-}" ] \
   && [ -n "$ADO_OP_REF" ]; then
  if command -v op >/dev/null 2>&1; then
    ado_pat=$(op_read "$ADO_OP_REF" || true)
    if [ -n "$ado_pat" ]; then
      AZURE_DEVOPS_EXT_PAT="$ado_pat"
      export AZURE_DEVOPS_EXT_PAT
      ENV_ARGS+=("-e" "AZURE_DEVOPS_EXT_PAT")
    fi
  fi
fi

# --ado-admin fallback: same shape as --ado above, separate PAT and op-ref
# (e.g. CLAUDE_DOCKER_ADO_ADMIN_OP_REF="op://claude-docker/AzureDevOps PAT ADMIN/credential").
# Kept as its own vault item so the elevated scopes can be revoked or expired
# without touching the everyday token.
if [ "$WITH_ADO_ADMIN" = "1" ] && [ -z "${AZURE_DEVOPS_ADMIN_PAT:-}" ]    && [ -n "${CLAUDE_DOCKER_ADO_ADMIN_OP_REF:-}" ]; then
  if command -v op >/dev/null 2>&1; then
    ado_admin_pat=$(op_read "$CLAUDE_DOCKER_ADO_ADMIN_OP_REF" || true)
    if [ -n "$ado_admin_pat" ]; then
      AZURE_DEVOPS_ADMIN_PAT="$ado_admin_pat"
      export AZURE_DEVOPS_ADMIN_PAT
      ENV_ARGS+=("-e" "AZURE_DEVOPS_ADMIN_PAT")
    fi
  fi
fi

# --jira fallback: when JIRA_API_TOKEN isn't pre-set on the host, read it
# from 1Password via `op read "$CLAUDE_DOCKER_JIRA_OP_REF"`. Same shape as
# the --ado fallback above — Atlassian API tokens aren't tied to a CLI
# tool with a config file on disk, so the source is opt-in via env var
# pointing at an op:// reference (e.g.
# CLAUDE_DOCKER_JIRA_OP_REF="op://SBP.DataChecks/jira/api-token"). Silent
# on failure: op missing, not signed in, or item absent — in-container
# Jira calls then fail loudly with HTTP 401, which is more debuggable
# than a half-injected token. JIRA_USER_EMAIL / JIRA_BASE_URL are
# forwarded as plain env vars (they're not secrets and Atlassian's Basic
# auth needs the email paired with the token); no op-read fallback for
# those — they're either in the host env or surfaced by the in-container
# project (e.g. its scripts/*.env file).
if [ "$WITH_JIRA" = "1" ] && [ -z "${JIRA_API_TOKEN:-}" ] \
   && [ -n "${CLAUDE_DOCKER_JIRA_OP_REF:-}" ]; then
  if command -v op >/dev/null 2>&1; then
    jira_tok=$(op_read "$CLAUDE_DOCKER_JIRA_OP_REF" || true)
    if [ -n "$jira_tok" ]; then
      JIRA_API_TOKEN="$jira_tok"
      export JIRA_API_TOKEN
      ENV_ARGS+=("-e" "JIRA_API_TOKEN")
    fi
  fi
fi

# --supabase fallback: when SUPABASE_ACCESS_TOKEN isn't pre-set on the host,
# read it from 1Password via `op read "$CLAUDE_DOCKER_SUPABASE_OP_REF"`. Same
# shape as the --ado/--jira fallbacks: a Supabase Personal Access Token lives
# in a password manager, not in a CLI config file on disk.
#
# Point the MCP server's env at "${SUPABASE_ACCESS_TOKEN}" instead of pasting
# the PAT in — Claude Code expands ${VAR} in an MCP `env` value from the
# container environment when it spawns the server (verified on 2.1.236). A
# pasted literal in ~/.claude.json cannot see a 1Password rotation, and that
# file lives in the persistent claude-code-root volume, so it survives every
# relaunch: the sandbox keeps getting 401 from a token that no longer exists
# while 1Password holds a working one, and restarting never helps because the
# literal *is* the source. Fails closed, like the --gh op-ref above.
if [ "$WITH_SUPABASE" = "1" ] && [ -z "${SUPABASE_ACCESS_TOKEN:-}" ] \
   && [ -n "${CLAUDE_DOCKER_SUPABASE_OP_REF:-}" ]; then
  if command -v op >/dev/null 2>&1; then
    supabase_tok=$(op_read "$CLAUDE_DOCKER_SUPABASE_OP_REF" || true)
    if [ -n "$supabase_tok" ]; then
      SUPABASE_ACCESS_TOKEN="$supabase_tok"
      export SUPABASE_ACCESS_TOKEN
      ENV_ARGS+=("-e" "SUPABASE_ACCESS_TOKEN")
    fi
  fi
fi

# --cloudflare fallback: when CLOUDFLARE_API_TOKEN isn't pre-set on the host,
# read it from 1Password via `op read "$CLAUDE_DOCKER_CLOUDFLARE_OP_REF"`. Same
# shape as the --ado/--jira/--supabase fallbacks: a Cloudflare API token lives
# in a password manager, not in a CLI config file on disk.
#
# Shorter chain than --supabase: wrangler reads CLOUDFLARE_API_TOKEN straight
# from the environment, so there is no ~/.claude.json MCP entry in the middle
# that could pin a stale literal — the forwarded env var IS the source and a
# rotation in 1Password lands on the next launch. Keep it that way: an
# in-container `wrangler login` writes an OAuth token under $HOME, which is the
# persistent claude-code-root volume, so that copy would survive every relaunch
# and reproduce the stale-credential failure --supabase was built to end.
#
# Non-fatal on failure: op missing, not signed in, or item absent — op_read
# warns and the credential is skipped, so wrangler then fails loudly with an
# auth error, which is more debuggable than a half-injected token.
if [ "$WITH_CLOUDFLARE" = "1" ] && [ -z "${CLOUDFLARE_API_TOKEN:-}" ] \
   && [ -n "${CLAUDE_DOCKER_CLOUDFLARE_OP_REF:-}" ]; then
  if command -v op >/dev/null 2>&1; then
    cloudflare_tok=$(op_read "$CLAUDE_DOCKER_CLOUDFLARE_OP_REF" || true)
    if [ -n "$cloudflare_tok" ]; then
      CLOUDFLARE_API_TOKEN="$cloudflare_tok"
      export CLOUDFLARE_API_TOKEN
      ENV_ARGS+=("-e" "CLOUDFLARE_API_TOKEN")
    fi
  fi
fi

# --openrouter fallback: when OPENROUTER_API_KEY isn't pre-set on the host, read
# it from 1Password via `op read "$CLAUDE_DOCKER_OPENROUTER_OP_REF"`. Same shape
# as --glab's, and deliberately with no more than that: host env var or op-ref,
# nothing else. Unlike --gh there is no CLI fallback omitted on purpose here —
# OpenRouter ships no CLI at all, so no on-disk login exists that could become a
# silent second token source.
#
# Forward a LOW-CAP DEV key, never the one a deployed Worker uses. The value
# reaches the container as `docker run -e`, so it is visible in host process
# listings and can land in shell history or a session transcript; the per-key
# spending cap in the OpenRouter console is what bounds that exposure, and caps
# are per key, so the cap and the blast radius only line up when the container
# key is its own key. Keep the production key out of every container: Cloudflare
# Worker secrets are write-only (`wrangler secret put` sets and overwrites but
# never reads back), so 1Password is that key's only record and rotating it
# means a redeploy as well.
#
# Non-fatal on failure: op missing, not signed in, or item absent — op_read
# warns and the credential is skipped, so OpenRouter then answers 401, which is
# more debuggable than a half-injected key.
if [ "$WITH_OPENROUTER" = "1" ] && [ -z "${OPENROUTER_API_KEY:-}" ] \
   && [ -n "${CLAUDE_DOCKER_OPENROUTER_OP_REF:-}" ]; then
  if command -v op >/dev/null 2>&1; then
    openrouter_key=$(op_read "$CLAUDE_DOCKER_OPENROUTER_OP_REF" || true)
    if [ -n "$openrouter_key" ]; then
      OPENROUTER_API_KEY="$openrouter_key"
      export OPENROUTER_API_KEY
      ENV_ARGS+=("-e" "OPENROUTER_API_KEY")
    fi
  fi
fi

# --sonar fallback: when SONAR_TOKEN isn't pre-set on the host, read it from
# 1Password via `op read "$CLAUDE_DOCKER_SONAR_OP_REF"`. Same shape as
# --glab/--openrouter: host env var or op-ref, nothing else. No CLI fallback is
# omitted on purpose here — sonar-scanner reads its token from the environment
# or a command-line argument and writes no login file, so no on-disk second
# token source exists to read.
#
# Forward a USER token, never a project analysis token. Analysis tokens are
# bound to a single project and answer 404 "Project doesn't exist" for any
# other — the same response SonarCloud gives an unauthorized caller asking
# about a private project, because it will not confirm that one exists. The two
# are indistinguishable from the response alone, so the wrong token type reads
# as a missing project rather than as an auth problem. That equivalence also
# sets the blast radius in the other direction: a user token is its account's
# access to the whole organisation, so mint it from an account whose visibility
# matches what the container should be able to see.
#
# Non-fatal on failure: op missing, not signed in, or item absent — op_read
# warns and the credential is skipped, so the Web API then answers 401 (or that
# same 404 on a private project), which is more debuggable than a half-injected
# token.
if [ "$WITH_SONAR" = "1" ] && [ -z "${SONAR_TOKEN:-}" ] \
   && [ -n "${CLAUDE_DOCKER_SONAR_OP_REF:-}" ]; then
  if command -v op >/dev/null 2>&1; then
    sonar_tok=$(op_read "$CLAUDE_DOCKER_SONAR_OP_REF" || true)
    if [ -n "$sonar_tok" ]; then
      SONAR_TOKEN="$sonar_tok"
      export SONAR_TOKEN
      ENV_ARGS+=("-e" "SONAR_TOKEN")
    fi
  fi
fi

# --cis fallback: when CIS_API_KEY isn't pre-set on the host, read it from
# 1Password via `op read "$CLAUDE_DOCKER_CIS_OP_REF"`. Same shape as --sonar.
if [ "$WITH_CIS" = "1" ] && [ -z "${CIS_API_KEY:-}" ] \
   && [ -n "${CLAUDE_DOCKER_CIS_OP_REF:-}" ]; then
  if command -v op >/dev/null 2>&1; then
    cis_key=$(op_read "$CLAUDE_DOCKER_CIS_OP_REF" || true)
    if [ -n "$cis_key" ]; then
      CIS_API_KEY="$cis_key"
      export CIS_API_KEY
      ENV_ARGS+=("-e" "CIS_API_KEY")
    fi
  fi
fi

# --npm-feed: the shared ~/.npmrc references `_password=${NPM_FEED_PASSWORD}`
# for the sbp-controltower SBP.Core.UI feed, and the --ado PAT can read it, so
# derive the value (base64 of the PAT, as .npmrc wants) instead of keeping a
# second PAT. Only CT boxes pass the flag.
if [ "$WITH_NPM_FEED" = "1" ]; then
  if [ "$WITH_ADO" != "1" ]; then
    echo "claude-docker: --npm-feed needs --ado (it derives the feed password from the ADO PAT)" >&2
    exit 1
  fi
  if [ -n "${AZURE_DEVOPS_EXT_PAT:-}" ]; then
    NPM_FEED_PASSWORD=$(printf '%s' "$AZURE_DEVOPS_EXT_PAT" | base64 | tr -d '\n')
    export NPM_FEED_PASSWORD
    ENV_ARGS+=("-e" "NPM_FEED_PASSWORD")
  fi
fi

# --mepdb fallback: when POSTGRES_TEST_URL isn't pre-set on the host, read the
# DSN from 1Password via `op read "$MEPDB_OP_REF"` (default
# op://claude-docker/brain-test-postgres/dsn). Same shape as the
# --ado/--jira/--supabase/--cloudflare fallbacks: a connection string lives in
# a password manager, not in a CLI config file on disk — and unlike those, the
# ref is defaulted (see MEPDB_OP_REF above), so the flag alone is the whole
# setup.
#
# Blast radius is different in kind from the token flags: a DSN is not a
# revocable API credential but direct database access, password included, for
# as long as that role exists. Keep the 1Password item pointed at a disposable
# test instance — the `_test` database the suite truncates between runs — never
# at anything holding real data.
#
# Non-fatal on failure: op_read warns and the variable is skipped, so the test
# suite then fails loudly on connect, which is more debuggable than a
# half-injected DSN.
if [ "$WITH_MEPDB" = "1" ] && [ -z "${POSTGRES_TEST_URL:-}" ] \
   && [ -n "$MEPDB_OP_REF" ]; then
  if command -v op >/dev/null 2>&1; then
    mepdb_dsn=$(op_read "$MEPDB_OP_REF" || true)
    if [ -n "$mepdb_dsn" ]; then
      POSTGRES_TEST_URL="$mepdb_dsn"
      export POSTGRES_TEST_URL
      ENV_ARGS+=("-e" "POSTGRES_TEST_URL")
    fi
  fi
fi

# --braindb fallback: the --mepdb block above for Brain's DSN. Same blast-radius
# caveat — keep the item on the disposable laslo_brain_test database only.
if [ "$WITH_BRAINDB" = "1" ] && [ -z "${BRAIN_TEST_DSN:-}" ] \
   && [ -n "$BRAINDB_OP_REF" ]; then
  if command -v op >/dev/null 2>&1; then
    braindb_dsn=$(op_read "$BRAINDB_OP_REF" || true)
    if [ -n "$braindb_dsn" ]; then
      BRAIN_TEST_DSN="$braindb_dsn"
      export BRAIN_TEST_DSN
      ENV_ARGS+=("-e" "BRAIN_TEST_DSN")
    fi
  fi
fi

# --brain fallback: each half of the Access token read on its own, so a host
# that pre-sets one var still gets the other from 1Password.
if [ "$WITH_BRAIN" = "1" ] && command -v op >/dev/null 2>&1; then
  if [ -z "${BRAIN_CF_ACCESS_CLIENT_ID:-}" ] && [ -n "$BRAIN_CF_ID_OP_REF" ]; then
    brain_cf_id=$(op_read "$BRAIN_CF_ID_OP_REF" || true)
    if [ -n "$brain_cf_id" ]; then
      BRAIN_CF_ACCESS_CLIENT_ID="$brain_cf_id"
      export BRAIN_CF_ACCESS_CLIENT_ID
      ENV_ARGS+=("-e" "BRAIN_CF_ACCESS_CLIENT_ID")
    fi
  fi
  if [ -z "${BRAIN_CF_ACCESS_CLIENT_SECRET:-}" ] && [ -n "$BRAIN_CF_SECRET_OP_REF" ]; then
    brain_cf_secret=$(op_read "$BRAIN_CF_SECRET_OP_REF" || true)
    if [ -n "$brain_cf_secret" ]; then
      BRAIN_CF_ACCESS_CLIENT_SECRET="$brain_cf_secret"
      export BRAIN_CF_ACCESS_CLIENT_SECRET
      ENV_ARGS+=("-e" "BRAIN_CF_ACCESS_CLIENT_SECRET")
    fi
  fi
fi

if [ "$WITH_BRAIN_NOTION" = "1" ] && [ -z "${BRAIN_NOTION_TOKEN:-}" ] \
   && [ -n "$BRAIN_NOTION_OP_REF" ] && command -v op >/dev/null 2>&1; then
  brain_notion_token=$(op_read "$BRAIN_NOTION_OP_REF" optional || true)
  if [ -n "$brain_notion_token" ]; then
    BRAIN_NOTION_TOKEN="$brain_notion_token"
    export BRAIN_NOTION_TOKEN
    ENV_ARGS+=("-e" "BRAIN_NOTION_TOKEN")
  fi
fi
# No token from either source: drop the flag, as for a missing id above, and
# take back the id's `-e` pair, which ENV_VARS already added.
if [ "$WITH_BRAIN_NOTION" = "1" ] && [ -z "${BRAIN_NOTION_TOKEN:-}" ]; then
  echo "claude-docker: --brain-notion skipped: BRAIN_NOTION_TOKEN is not set and could not be read from 1Password (CLAUDE_DOCKER_BRAIN_NOTION_OP_REF)" >&2
  WITH_BRAIN_NOTION=0
  unset BRAIN_NOTION_TEST_DATABASE_ID
  bn_keep=()
  for ((bn_i = 0; bn_i < ${#ENV_ARGS[@]}; bn_i++)); do
    if [ "${ENV_ARGS[bn_i]}" = "-e" ] \
       && [ "${ENV_ARGS[bn_i+1]:-}" = "BRAIN_NOTION_TEST_DATABASE_ID" ]; then
      bn_i=$((bn_i + 1)); continue
    fi
    bn_keep+=("${ENV_ARGS[bn_i]}")
  done
  ENV_ARGS=("${bn_keep[@]}")
  unset bn_keep bn_i
fi

# Fill one --rr-e2e account field from 1Password when the host has not already
# set it. $1 = env var to fill, $2 = op:// item ref, $3 = field name. Four
# explicit calls rather than a table, because an op:// ref contains ':' and any
# colon-delimited "var:ref:field" list would split in the wrong place.
rr_e2e_fill() {
  [ -n "${!1:-}" ] && return 0   # host env wins; ENV_VARS already forwarded it
  [ -n "$2" ] || return 0        # ref set to "" — 1Password path switched off
  rr_val=$(op_read "$2/$3" || true)
  [ -n "$rr_val" ] || return 0
  export "$1=$rr_val"
  ENV_ARGS+=("-e" "$1")
  unset rr_val
}

# --rr-e2e fallback: read the two RingRecipe test accounts from 1Password. Same
# shape as the --ado/--jira/--supabase/--cloudflare fallbacks, with --mepdb's
# defaulted ref, so the flag alone is the whole setup.
#
# The flag exists because the consumer cannot do the read itself: the E2Es run
# *inside* the container, which has neither `op` nor any 1Password identity. The
# host reads at launch and the passwords then exist only in the container's
# process environment — which is the point, since Flutter/tool/e2e.sh has no
# file fallback and RingRecipe's goal is no password on disk. They do still
# reach the test process argv as --dart-define values: off-disk is what this
# buys, not out-of-memory.
#
# Non-fatal per field, like every other block: op_read warns and the variable is
# skipped. That degrades well here — e2e.sh names the variables it is missing
# and exits 1, so a partial read points at itself instead of surfacing later as
# a Flutter authentication error.
if [ "$WITH_RR_E2E" = "1" ]; then
  if command -v op >/dev/null 2>&1; then
    rr_e2e_fill E2E_EMAIL     "$RR_E2E_OP_ITEM"  username
    rr_e2e_fill E2E_PASSWORD  "$RR_E2E_OP_ITEM"  password
    rr_e2e_fill E2E2_EMAIL    "$RR_E2E2_OP_ITEM" username
    rr_e2e_fill E2E2_PASSWORD "$RR_E2E2_OP_ITEM" password
  fi
fi

# --hetzner-infra fallback: read HCLOUD_TOKEN from the infra vault with the
# infra service account (see HETZNER_OP_REF above for why it is a second one).
# The account switch happens inside the $(...) that does the read, so the
# exported OP_SERVICE_ACCOUNT_TOKEN dies with that subshell: every other read
# in this launch keeps the everyday account, and nothing here forwards either
# token into the container. OP_PREFLIGHT_OK is reset in there too, because a
# failed everyday preflight (under CLAUDE_DOCKER_OP_OPTIONAL=1) says nothing
# about this account.
#
# A missing or empty token file, or one without the `ops_` prefix every
# service-account token has, is a failure, not a skip: logged to
# OP_FAIL_LOG like a failed read, so the post-condition gate aborts the launch.
# Only the path is printed, never the file's contents.
if [ "$WITH_HETZNER_INFRA" = "1" ] && [ -z "${HCLOUD_TOKEN:-}" ] \
   && [ -n "$HETZNER_OP_REF" ]; then
  if command -v op >/dev/null 2>&1; then
    if [ -n "$HETZNER_OP_TOKEN_FILE" ] && [ ! -s "$HETZNER_OP_TOKEN_FILE" ]; then
      echo "claude-docker: --hetzner-infra: infra service-account token file missing or empty: $HETZNER_OP_TOKEN_FILE" >&2
      echo "claude-docker:   Paste the token of the service account that can read $HETZNER_OP_REF into that file (chmod 600)." >&2
      printf '%s\n' "$HETZNER_OP_REF" >> "$OP_FAIL_LOG"
    elif [ -n "$HETZNER_OP_TOKEN_FILE" ] \
         && [ "$(head -c 4 "$HETZNER_OP_TOKEN_FILE")" != "ops_" ]; then
      # Every 1Password service-account token starts with `ops_`. Anything
      # else is almost certainly the Hetzner API token pasted into the wrong
      # file (2026-10-10). op would only say "format is invalid", and op_read's
      # 403 hint would then blame an expired token.
      echo "claude-docker: --hetzner-infra: $HETZNER_OP_TOKEN_FILE does not hold a 1Password service-account token (no 'ops_' prefix)." >&2
      echo "claude-docker:   Likely the Hetzner API token itself. Paste the infra service account's token (ops_..., ~850 chars) into that file instead." >&2
      printf '%s\n' "$HETZNER_OP_REF" >> "$OP_FAIL_LOG"
    else
      hcloud_tok=$(
        if [ -n "$HETZNER_OP_TOKEN_FILE" ]; then
          OP_SERVICE_ACCOUNT_TOKEN=$(tr -d '\r\n' < "$HETZNER_OP_TOKEN_FILE")
          export OP_SERVICE_ACCOUNT_TOKEN
          OP_PREFLIGHT_OK=1
        fi
        op_read "$HETZNER_OP_REF"
      ) || true
      if [ -n "$hcloud_tok" ]; then
        HCLOUD_TOKEN="$hcloud_tok"
        export HCLOUD_TOKEN
        ENV_ARGS+=("-e" "HCLOUD_TOKEN")
      elif [ -n "$HETZNER_OP_TOKEN_FILE" ]; then
        echo "claude-docker:   (that read used the infra service account from $HETZNER_OP_TOKEN_FILE, not the everyday one — a 403 means that token is expired or revoked)" >&2
      fi
      unset hcloud_tok
    fi
  fi
fi

# Forward the host lists into the container so the entrypoint can install a
# per-host git credential helper for each. When empty (GitHub: no config /
# unparseable; GitLab: CLAUDE_DOCKER_GITLAB_HOSTS unset), the entrypoint
# defaults to the canonical public host.
[ -n "$gh_hosts" ]   && ENV_ARGS+=("-e" "CLAUDE_DOCKER_GITHUB_HOSTS=$gh_hosts")
[ -n "$glab_hosts" ] && ENV_ARGS+=("-e" "CLAUDE_DOCKER_GITLAB_HOSTS=$glab_hosts")

# Azure DevOps host list: no host-side config to enumerate (PATs are not
# tied to a CLI tool with a config file on disk like gh/glab), so default
# to dev.azure.com and honor CLAUDE_DOCKER_ADO_HOSTS as the override.
# Forward only when --ado is set; the entrypoint gates injection on the
# token being present, so no helper is installed for sessions that didn't
# opt in even if the env var leaked.
if [ "$WITH_ADO" = "1" ]; then
  ado_hosts="${CLAUDE_DOCKER_ADO_HOSTS:-dev.azure.com}"
  ENV_ARGS+=("-e" "CLAUDE_DOCKER_ADO_HOSTS=$ado_hosts")
fi

# Forward host git identity so in-container `git commit` works without a
# per-invocation `-c user.email=...` dance. Non-opt-in: user.name/user.email
# are already on every public commit the user has ever made, so there is no
# credential to gate. GIT_AUTHOR_* / GIT_COMMITTER_* take precedence over
# config and are sufficient for commits; we deliberately skip signing and
# other host-specific settings (credential helpers, hooks) that wouldn't
# work in the container anyway.
if command -v git >/dev/null 2>&1; then
  if git_name=$(git config --global --get user.name 2>/dev/null) && [ -n "$git_name" ]; then
    ENV_ARGS+=("-e" "GIT_AUTHOR_NAME=$git_name" "-e" "GIT_COMMITTER_NAME=$git_name")
  fi
  if git_email=$(git config --global --get user.email 2>/dev/null) && [ -n "$git_email" ]; then
    ENV_ARGS+=("-e" "GIT_AUTHOR_EMAIL=$git_email" "-e" "GIT_COMMITTER_EMAIL=$git_email")
  fi
fi

# Surface active opt-ins in-container via CLAUDE_DOCKER_FLAGS so the statusline
# wrapper (below) can tag the session with what was actually granted. Order
# mirrors the README table so the tag reads predictably.
# --yolo is omitted intentionally: Claude Code already shows the permission
# mode in its UI, so duplicating it here would just be noise.
DOCKER_FLAGS=()
[ "$WITH_GH" = "1" ]       && DOCKER_FLAGS+=("gh")
[ "$WITH_AWS" = "1" ]      && DOCKER_FLAGS+=("aws")
[ "$WITH_GLAB" = "1" ]     && DOCKER_FLAGS+=("glab")
[ "$WITH_TFE" = "1" ]      && DOCKER_FLAGS+=("tfe")
[ "$WITH_TOFU" = "1" ]     && DOCKER_FLAGS+=("tofu")
# A profile tags itself; a default box may carry a display-only label.
ADO_TAG=${ADO_PROFILE:-${CLAUDE_DOCKER_ADO_LABEL:-}}
[ "$WITH_ADO" = "1" ]      && DOCKER_FLAGS+=("ado${ADO_TAG:+:$ADO_TAG}")
[ "$WITH_ADO_ADMIN" = "1" ] && DOCKER_FLAGS+=("ado-admin")
[ "$WITH_JIRA" = "1" ]     && DOCKER_FLAGS+=("jira")
[ "$WITH_SUPABASE" = "1" ] && DOCKER_FLAGS+=("supabase")
[ "$WITH_CLOUDFLARE" = "1" ] && DOCKER_FLAGS+=("cloudflare")
[ "$WITH_OPENROUTER" = "1" ] && DOCKER_FLAGS+=("openrouter")
[ "$WITH_SONAR" = "1" ]    && DOCKER_FLAGS+=("sonar")
[ "$WITH_CIS" = "1" ]      && DOCKER_FLAGS+=("cis")
[ "$WITH_NPM_FEED" = "1" ] && DOCKER_FLAGS+=("npm-feed")
[ "$WITH_MEPDB" = "1" ]    && DOCKER_FLAGS+=("mepdb")
[ "$WITH_BRAINDB" = "1" ]  && DOCKER_FLAGS+=("braindb")
[ "$WITH_BRAIN" = "1" ]    && DOCKER_FLAGS+=("brain")
[ "$WITH_BRAIN_NOTION" = "1" ] && DOCKER_FLAGS+=("brain-notion")
[ "$WITH_RR_E2E" = "1" ]   && DOCKER_FLAGS+=("rr-e2e")
[ "$WITH_HETZNER_INFRA" = "1" ] && DOCKER_FLAGS+=("hetzner-infra")
[ "$WITH_CLAUDE_AUTH" = "1" ] && DOCKER_FLAGS+=("auth")
[ -n "$NETWORK" ]          && DOCKER_FLAGS+=("net:$NETWORK")
[ "$EPHEMERAL" = "1" ]     && DOCKER_FLAGS+=("ephemeral")
[ "$RO_WORKSPACES" = "1" ] && DOCKER_FLAGS+=("ro")
if [ "${#DOCKER_FLAGS[@]}" -gt 0 ]; then
  old_ifs=$IFS; IFS=','; DOCKER_FLAGS_CSV="${DOCKER_FLAGS[*]}"; IFS=$old_ifs
  ENV_ARGS+=("-e" "CLAUDE_DOCKER_FLAGS=$DOCKER_FLAGS_CSV")
fi

# Host Claude config parity: mount host config items read-only into the container.
# Directories: resolve the top-level symlink so Docker gets a real path under
# /Users (which is the only host path Colima shares into its VM by default;
# Docker Desktop also shares it). The statusline wrapper is generated content
# so it still needs a real stage dir — stage that under $HOME for the same
# reason: /tmp and $TMPDIR are NOT shared by Colima's default mount config,
# so any bind-mount from those paths silently yields an empty mountpoint in
# the container. $TMPDIR on macOS is /var/folders/... (not shared by either
# runtime); /tmp is shared by Docker Desktop only.
stage_root="$HOME/.cache/claude-docker"
mkdir -p "$stage_root"
# Clear stage dirs that killed launches left behind (spec 0026).
# shellcheck source=lib/stage-dirs.sh
. "$SELF_DIR/lib/stage-dirs.sh"
stage_dirs_sweep "$stage_root"
stage=$(mktemp -d "$stage_root/host.XXXXXX")
echo "$$" >"$stage/.owner"
# `case` instead of `[[ ]]` for bash 3.2 friendliness inside the trap string.
# $HOME is expanded at trap execution time, * is a glob wildcard.
# shellcheck source=lib/stage.sh
. "$SELF_DIR/lib/stage.sh"
CLAUDE_AUTH_SYNC_PID=
trap 'rm -f "$OP_FAIL_LOG"; case "$stage" in "$HOME/.cache/claude-docker/host."*) rm -rf "$stage" ;; esac; stage_teardown; [ -z "$CLAUDE_AUTH_SYNC_PID" ] || kill "$CLAUDE_AUTH_SYNC_PID" 2>/dev/null; :' EXIT

for item in agents commands skills; do
  src="$CLAUDE_CONFIG_DIR/$item"
  # Resolve top-level symlink so cp -RL gets a real directory path, not a link.
  # Hop counter guards against pathological symlink cycles (a -> b -> a).
  hops=0
  while [ -L "$src" ] && [ "$hops" -lt 10 ]; do
    link=$(readlink "$src")
    case "$link" in /*) src="$link" ;; *) src="$(dirname "$src")/$link" ;; esac
    hops=$((hops + 1))
  done
  if [ -d "$src" ]; then
    # cp -RL dereferences all symlinks within the tree so internal symlinks
    # (e.g. skills/foo -> ~/git/repo/skills/foo) resolve inside the container.
    cp -RL "$src" "$stage/$item"
    MOUNT_ARGS+=("-v" "$stage/$item:/home/claude/.claude/$item:ro")
  fi
done

# Wrapper-shipped hooks: ship with the docker repo itself so every container
# spawned by this wrapper gets them, independent of the user's host .claude
# config. Activation still requires the user's settings.docker.json to wire
# the hook commands into Claude's hook events.
if [ -d "$SELF_DIR/hooks" ]; then
  cp -RL "$SELF_DIR/hooks" "$stage/hooks"
  MOUNT_ARGS+=("-v" "$stage/hooks:/home/claude/.claude/hooks:ro")
fi
if [ -f "$CLAUDE_CONFIG_DIR/CLAUDE.md" ]; then
  MOUNT_ARGS+=("-v" "$CLAUDE_CONFIG_DIR/CLAUDE.md:/home/claude/.claude/CLAUDE.md:ro")
fi
# inat user rules live beside the real config dir (pwd -P resolves links on
# bash 3.2). Only rules/ is mounted; the rest of .inat is host state.
rules_home=$(cd "$CLAUDE_CONFIG_DIR" 2>/dev/null && pwd -P)
rules_home=${rules_home%/*}
if [ -n "$rules_home" ] && [ -d "$rules_home/.inat/rules" ]; then
  MOUNT_ARGS+=("-v" "$rules_home/.inat/rules:/home/claude/.inat/rules:ro")
elif grep -qF '~/.inat/rules/' "$CLAUDE_CONFIG_DIR/CLAUDE.md" 2>/dev/null; then
  echo "claude-docker: no $rules_home/.inat/rules; inat rules not mounted" >&2
fi

# Statusline: mount the host script as-is, plus a thin wrapper at the canonical
# path that prints the host statusline, then a second line with a yellow
# `docker:<flags>` tag when CLAUDE_DOCKER_FLAGS is set and a red
# `token-dead:<flags>` tag when the launch-time token probe saw a rejected
# token (CLAUDE_DOCKER_REJECTED_TOKENS, set further down), then the cyan `cold`
# and green `handoff ready` markers from hooks/idle-handoff.py when it is
# shipped and wired in settings.json (spec 0022 REQ-7: a parked, unwired
# hook would otherwise show a handoff nothing will ever consume). With no tag it is a passthrough, one line, so a plain
# run looks like the host (spec 0021).
if [ -f "$CLAUDE_CONFIG_DIR/statusline-command.sh" ]; then
  cat >"$stage/statusline-command.sh" <<'WRAP'
#!/bin/sh
# claude-docker wrapper — host statusline on line 1, opt-in tags on line 2.
input=$(cat)
body=$(printf '%s' "$input" | sh /home/claude/.claude/statusline-command.original.sh)
tag=""
[ -n "${CLAUDE_DOCKER_FLAGS:-}" ] \
  && tag=$(printf '\033[33mdocker:%s\033[0m' "$CLAUDE_DOCKER_FLAGS")
[ -n "${CLAUDE_DOCKER_REJECTED_TOKENS:-}" ] \
  && tag="$tag${tag:+ }$(printf '\033[31mtoken-dead:%s\033[0m' "$CLAUDE_DOCKER_REJECTED_TOKENS")"
idle=/home/claude/.claude/hooks/idle-handoff.py
settings=/home/claude/.claude/settings.json
[ -f "$idle" ] && grep -q idle-handoff.py "$settings" 2>/dev/null \
  && extra=$(printf '%s' "$input" | python3 "$idle" tags 2>/dev/null) \
  && [ -n "$extra" ] && tag="$tag${tag:+ }$extra"
if [ -z "$tag" ]; then printf '%s' "$body"
elif [ -z "$body" ]; then printf '%s' "$tag"
else printf '%s\n%s' "$body" "$tag"
fi
WRAP
  chmod +x "$stage/statusline-command.sh"
  MOUNT_ARGS+=(
    "-v" "$CLAUDE_CONFIG_DIR/statusline-command.sh:/home/claude/.claude/statusline-command.original.sh:ro"
    "-v" "$stage/statusline-command.sh:/home/claude/.claude/statusline-command.sh:ro"
  )
fi
# Mount settings.docker.json read-only as a *seed* (not directly as
# settings.json): the entrypoint copies it onto a real, writable
# settings.json on every start. A read-only single-file bind mount can't be
# written or rename()'d over, so in-session settings writes — `/effort`
# above all — failed with EBUSY. The on-start default always tracks this
# seed, but the copy lands on the shared claude-code-home volume. So a
# container start resets settings.json for every running container, and
# `/effort` changes are shared too. That is accepted; entrypoint.sh records
# why the per-container alternatives fail.
[ -f "$CLAUDE_CONFIG_DIR/settings.docker.json" ] \
  && MOUNT_ARGS+=("-v" "$CLAUDE_CONFIG_DIR/settings.docker.json:/home/claude/.claude/settings.docker.json:ro")

# --claude-auth: share the host Claude OAuth login with the container.
# The box mounts a STAGING COPY of the host credentials file, not the host
# file itself. A single-file bind mount pins the host file's inode; a host
# /logout + /login replaces the file (new inode), so a running box kept the
# old, dead token. Claude Code refuses credentials reached through a symlink,
# so mounting the directory and symlinking is not an option either. Instead
# lib/claude_auth_sync.py seeds the staging file from the host file, and a
# background loop keeps the two in two-way sync every 5 seconds (under a
# lock): a host re-login reaches the box, an in-box token refresh reaches the
# host file, no relaunch needed. The loop is killed by the EXIT trap and
# exits on its own if run.sh dies; its errors go to sync.log in the staging dir.
# Staging dir: $HOME/.cache/claude-docker/claude-auth (tests override it with
# CLAUDE_DOCKER_AUTH_STAGING_DIR). The security exposure is unchanged: it is
# still opt-in, and a --yolo container can read/write the real credential
# (exfil surface via a prompt-injected workspace file). Fails loudly if the
# host has never logged in.
if [ "$WITH_CLAUDE_AUTH" = "1" ]; then
  if [ -f "$CLAUDE_CONFIG_DIR/.credentials.json" ]; then
    auth_dir="${CLAUDE_DOCKER_AUTH_STAGING_DIR:-$HOME/.cache/claude-docker/claude-auth}"
    auth_staging="$auth_dir/.credentials.json"
    auth_sync="$SELF_DIR/lib/claude_auth_sync.py"
    if python3 "$auth_sync" seed "$CLAUDE_CONFIG_DIR/.credentials.json" "$auth_staging"; then
      MOUNT_ARGS+=("-v" "$auth_staging:/home/claude/.claude/.credentials.json")
      python3 "$auth_sync" loop "$CLAUDE_CONFIG_DIR/.credentials.json" "$auth_staging" </dev/null >/dev/null 2>>"$auth_dir/sync.log" &
      CLAUDE_AUTH_SYNC_PID=$!
    else
      # Never block a launch on the sync: fall back to the direct mount
      # (works until the next host re-login).
      echo "claude-docker: --claude-auth could not stage the credentials; mounting the host file directly (a host re-login will need a relaunch)" >&2
      MOUNT_ARGS+=("-v" "$CLAUDE_CONFIG_DIR/.credentials.json:/home/claude/.claude/.credentials.json")
    fi
  else
    echo "claude-docker: --claude-auth set but $CLAUDE_CONFIG_DIR/.credentials.json not found; run 'claude' and /login on the host first" >&2
    exit 1
  fi
fi

CMD=(claude)
# Grant claude read/write access to every mounted workspace, not just cwd.
# Index 0 is already cwd, so skip it. Repeat --add-dir is allowed; we don't
# dedupe against any user-supplied --add-dir after `--`.
n=${#CONTAINER_PATHS[@]}
i=1
while [ "$i" -lt "$n" ]; do
  CMD+=("--add-dir" "${CONTAINER_PATHS[$i]}")
  i=$((i + 1))
done
[ "${#CLAUDE_FLAGS[@]}" -gt 0 ] && CMD+=("${CLAUDE_FLAGS[@]}")
# CLAUDE_DOCKER_TMUX=1   → plain tmux (works in any terminal)
# CLAUDE_DOCKER_TMUX=cc  → tmux -CC, iTerm2 control mode (native panes on macOS).
#                          Host must NOT already be inside tmux -CC — nesting
#                          collapses the inner server to plain splits.
# Wrap claude so a fast non-zero exit (e.g. `claude -w` from a non-git dir)
# stays readable: tmux tears the pane down the moment its command exits AND
# always returns 0 itself, so without this hold the user sees neither the
# error message nor a non-zero status — the wrapper just appears to no-op.
HOLD_ON_ERR='"$@"; rc=$?; if [ $rc -ne 0 ]; then printf "\n[claude exited %d — press Enter to close] " "$rc" >&2; read -r _; fi; exit $rc'
case "${CLAUDE_DOCKER_TMUX:-0}" in
  cc|CC) CMD=(tmux -u -CC new-session -A -s claude sh -c "$HOLD_ON_ERR" _ "${CMD[@]}") ;;
  1)     CMD=(tmux -u     new-session -A -s claude sh -c "$HOLD_ON_ERR" _ "${CMD[@]}") ;;
esac

# Persistent named volumes carry OAuth tokens, gh login, conversation history.
# --ephemeral skips them for one-shot untrusted sessions. Prepend to MOUNT_ARGS
# so the docker run line has no conditionally-empty array (bash 3.2 set -u).
if [ "$EPHEMERAL" = "0" ]; then
  # Mask persisted in-container auth state when the opt-in flag is off, so a
  # prior `gh`/`glab`/`terraform`/`tofu` auth login stored under
  # claude-code-root doesn't leak into a session the user didn't ask to grant
  # those creds to. The ~/.terraform.d mask is gated on both --tfe and
  # --tofu being off: `terraform login` and `tofu login` write the same path,
  # so either flag is sufficient consent to expose it.
  # The masks are owned by the box user: a bare tmpfs is root 0755, and gh or
  # glab writing its first config there would fail with EACCES.
  # A GitHub profile box is masked too: the stored login is the default
  # box's, and gh's git helper would fall back to it.
  if [ "$WITH_GH" = "0" ] || [ -n "$GH_PROFILE" ]; then
    MOUNT_ARGS+=("--tmpfs" "/home/claude/.config/gh:$TMPFS_USER_OPTS")
  fi
  # glab-cli is ALWAYS masked (not gated on --glab): --glab no longer mounts
  # the host config and GitLab auth is GITLAB_TOKEN-only, so no persisted
  # in-container glab login may ever act as a credential source or shadow the
  # op-ref.
  MOUNT_ARGS+=("--tmpfs" "/home/claude/.config/glab-cli:$TMPFS_USER_OPTS")
  [ "$WITH_TFE" = "0" ] && [ "$WITH_TOFU" = "0" ] && MOUNT_ARGS+=("--tmpfs" "/home/claude/.terraform.d:$TMPFS_USER_OPTS")
  # az state (an az login's MSAL token cache, az devops login/configure: a PAT
  # and the SBP default org/project) is visible only to default --ado boxes.
  # On 2026-11-19 an SBP PAT was found in ~/.azure/azuredevops, readable from
  # every box, client boxes included. All of ~/.azure since 0029: the
  # azure-devops extension az devops needs now ships in the azure feature.
  if [ "$WITH_ADO" = "0" ] || [ -n "$ADO_PROFILE" ]; then
    MOUNT_ARGS+=("--tmpfs" "/home/claude/.azure:$TMPFS_USER_OPTS")
    MOUNT_ARGS+=("--tmpfs" "/home/claude/.azure-devops:$TMPFS_USER_OPTS")
  fi
  # ~/.aws is ALWAYS masked: the entrypoint writes --aws static keys to
  # ~/.aws/credentials, which on the volume outlived the box. On 2026-11-24 an
  # Aegon key was found there, readable from every box. Under --aws the :ro
  # config/sso binds (deeper paths) are mounted on top of this tmpfs.
  MOUNT_ARGS+=("--tmpfs" "/home/claude/.aws:$TMPFS_USER_OPTS")
  # ~/.config/ai-transcribe is ALWAYS masked (0029): its api-key sat on the
  # volume, readable from every box, and no box uses it.
  MOUNT_ARGS+=("--tmpfs" "/home/claude/.config/ai-transcribe:$TMPFS_USER_OPTS")
  MOUNT_ARGS=(-v claude-code-root:/home/claude -v claude-code-home:/home/claude/.claude "${MOUNT_ARGS[@]}")
fi

# --host-net / CLAUDE_DOCKER_NETWORK: join the given docker network (typically
# "host") instead of the default bridge. Required on corporate networks where a
# VPN lowers the host uplink MTU below Docker's bridge MTU (1500): Docker
# Desktop's bridge/NAT egress ignores the container/bridge MTU and drops
# oversized TLS handshake packets, which surfaces as a bogus API
# certificate/connection error. Appended to MOUNT_ARGS — already a general
# docker-run-options array (it carries the --tmpfs masks), so the always-
# non-empty expansion below stays bash-3.2 / set -u safe.
[ -n "$NETWORK" ] && MOUNT_ARGS+=("--network" "$NETWORK")

# --braindb: sit on brain-test-postgres's own network and talk to it container
# to container. Docker Desktop's host.docker.internal:47401 forward drops
# connects under the suite's load (11-60 s stalls, asyncpg TimeoutError,
# measured 2026-11-25). The network is read off the running container, not
# derived from the compose project name. Only the in-box copy of the DSN
# changes: host-side tests keep 127.0.0.1:47401. Every failure aborts; a box
# silently left on the forward would just bring the flake back. Messages never
# carry the DSN, it holds the password.
braindb_dsn_in_box() {
  local scheme rest authority userinfo=
  case $1 in *://*) ;; *) return 1 ;; esac
  scheme=${1%%://*}
  rest=${1#*://}
  authority=${rest%%[/?]*}
  case $authority in *@*) userinfo="${authority%@*}@" ;; esac
  printf '%s://%sbrain-test-postgres:5432%s' "$scheme" "$userinfo" "${rest:${#authority}}"
}
if [ "$WITH_BRAINDB" = "1" ]; then
  if [ -n "$NETWORK" ]; then
    echo "claude-docker: --braindb joins brain-test-postgres's network and cannot combine with --host-net / CLAUDE_DOCKER_NETWORK ($NETWORK). Aborting." >&2
    exit 1
  fi
  braindb_nets=$(docker inspect -f '{{if .State.Running}}{{range $k, $v := .NetworkSettings.Networks}}{{$k}} {{end}}{{end}}' \
    brain-test-postgres 2>/dev/null || true)
  # Word-split on purpose: network names hold no spaces.
  read -r -a braindb_net_list <<<"$braindb_nets"
  if [ "${#braindb_net_list[@]}" -ne 1 ]; then
    echo "claude-docker: --braindb needs brain-test-postgres running on exactly one docker network (found: ${braindb_nets:-not running}). Start it with cd-brain, or compose.test.yml in laslo/brain. Aborting." >&2
    exit 1
  fi
  MOUNT_ARGS+=("--network" "${braindb_net_list[0]}")
  if [ -n "${BRAIN_TEST_DSN:-}" ]; then
    if ! BRAIN_TEST_DSN=$(braindb_dsn_in_box "$BRAIN_TEST_DSN"); then
      echo "claude-docker: --braindb: BRAIN_TEST_DSN is not a scheme:// URL, so its host can't be pointed at brain-test-postgres. Aborting." >&2
      exit 1
    fi
    export BRAIN_TEST_DSN
  fi
fi

# --- credential post-conditions: never launch a half-credentialled container
#
# Two gates, both here so every credential block above has finished, both with
# the same CLAUDE_DOCKER_OP_OPTIONAL escape hatch as the preflight.
#
# Why this exists: on 2026-09-23 a `cd-mep` launch came up with GH_TOKEN but no
# POSTGRES_TEST_URL. Flag parsing, the op-ref and the vault grant were all fine
# — one `op read` had failed, op_read warned on stderr exactly as designed, and
# Claude Code then repainted the terminal over the warning. From inside the
# container a skipped credential is indistinguishable from one that was never
# asked for, and the myEntryPoint suite answered by *skipping* 329 Postgres
# tests, which reads as a pass. Same reasoning as that repo's BRAIN_REQUIRE_DB=1
# switch: a silent skip is worse than a hard failure.
#
# (1) $OP_FAIL_LOG catches every op_read that returned non-zero.
# (2) The end-state assertion catches a flag that injected nothing *without* an
#     op_read failure — e.g. its *_OP_REF deliberately set to "" and no host env
#     var behind it. Asserting the end state beats trusting the path to it.
#
# --aws and --tfe/--tofu are deliberately NOT asserted: both also carry
# credentials by read-only mount (~/.aws/config + ~/.aws/sso,
# ~/.terraform.d/credentials.tfrc.json), so an empty env var is the normal
# SSO / on-disk-token case there rather than a failure.
cred_missing=""
# $1 = flag as the user types it, $2.. = env vars of which ANY ONE non-empty
# satisfies the flag (--gh takes either token name; --rr-e2e allows one of its
# two accounts to be switched off).
cred_require() {
  cred_flag=$1; shift
  for cred_v in "$@"; do
    [ -n "${!cred_v:-}" ] && return 0
  done
  cred_missing="$cred_missing  $cred_flag - none of ($*) is set
"
  return 0
}
[ "$WITH_GH" = "1" ]         && cred_require --gh GH_TOKEN GITHUB_TOKEN
[ "$WITH_GLAB" = "1" ]       && cred_require --glab GITLAB_TOKEN
[ "$WITH_ADO" = "1" ]        && cred_require --ado AZURE_DEVOPS_EXT_PAT
[ "$WITH_ADO_ADMIN" = "1" ]  && cred_require --ado-admin AZURE_DEVOPS_ADMIN_PAT
[ "$WITH_JIRA" = "1" ]       && cred_require --jira JIRA_API_TOKEN
[ "$WITH_SUPABASE" = "1" ]   && cred_require --supabase SUPABASE_ACCESS_TOKEN
[ "$WITH_CLOUDFLARE" = "1" ] && cred_require --cloudflare CLOUDFLARE_API_TOKEN
[ "$WITH_OPENROUTER" = "1" ] && cred_require --openrouter OPENROUTER_API_KEY
[ "$WITH_SONAR" = "1" ]      && cred_require --sonar SONAR_TOKEN
[ "$WITH_CIS" = "1" ]        && cred_require --cis CIS_API_KEY
[ "$WITH_MEPDB" = "1" ]      && cred_require --mepdb POSTGRES_TEST_URL
[ "$WITH_BRAINDB" = "1" ]    && cred_require --braindb BRAIN_TEST_DSN
# Both headers are required, so each var is asserted on its own.
[ "$WITH_BRAIN" = "1" ]      && cred_require --brain BRAIN_CF_ACCESS_CLIENT_ID
[ "$WITH_BRAIN" = "1" ]      && cred_require --brain BRAIN_CF_ACCESS_CLIENT_SECRET
[ "$WITH_RR_E2E" = "1" ]     && cred_require --rr-e2e E2E_PASSWORD E2E2_PASSWORD
[ "$WITH_HETZNER_INFRA" = "1" ] && cred_require --hetzner-infra HCLOUD_TOKEN

# A profile box without its PAT never launches: CLAUDE_DOCKER_OP_OPTIONAL
# would start it empty, and the next ADO call would go out unauthenticated.
if [ -n "$ADO_PROFILE" ] && [ -z "${AZURE_DEVOPS_EXT_PAT:-}" ]; then
  echo "claude-docker: ADO profile '$ADO_PROFILE' got no PAT from $ADO_OP_REF_VAR. Aborting; CLAUDE_DOCKER_OP_OPTIONAL does not apply to ADO profiles." >&2
  exit 1
fi
if [ -n "$GH_PROFILE" ] && [ -z "${GH_TOKEN:-}" ]; then
  echo "claude-docker: GitHub profile '$GH_PROFILE' got no token from $GH_OP_REF_VAR. Aborting; CLAUDE_DOCKER_OP_OPTIONAL does not apply to GitHub profiles." >&2
  exit 1
fi

launch_blocked=0
if [ -s "$OP_FAIL_LOG" ]; then
  launch_blocked=1
  echo "claude-docker: 1Password did not deliver these refs (see the per-ref error above):" >&2
  while IFS= read -r cred_ref; do
    echo "claude-docker:   $cred_ref" >&2
  done < "$OP_FAIL_LOG"
fi
if [ -n "$cred_missing" ]; then
  launch_blocked=1
  echo "claude-docker: these flags were accepted but injected nothing:" >&2
  printf '%s' "$cred_missing" | while IFS= read -r cred_line; do
    echo "claude-docker: $cred_line" >&2
  done
fi
if [ "$launch_blocked" = "1" ]; then
  if [ "${CLAUDE_DOCKER_OP_OPTIONAL:-0}" = "1" ]; then
    echo "claude-docker:   CLAUDE_DOCKER_OP_OPTIONAL=1 set - launching anyway; the container will be missing the credentials above." >&2
  else
    echo "claude-docker:   Aborting before launch. A container that starts without a credential it was asked for looks identical to a working one from the inside." >&2
    echo "claude-docker:   A single failed read is often a transient 'op read' timeout - just re-run, or raise CLAUDE_DOCKER_OP_TIMEOUT (currently ${OP_READ_TIMEOUT}s) if it persists." >&2
    echo "claude-docker:   To start without these credentials anyway: CLAUDE_DOCKER_OP_OPTIONAL=1" >&2
    exit 1
  fi
fi
# --- end credential post-conditions ---

# Present is not the same as accepted: one identity request per credential
# flag, warning on a rejected token and never blocking. See lib/token-probe.sh.
# shellcheck source=lib/token-probe.sh
. "$SELF_DIR/lib/token-probe.sh"
token_probe_all
[ -n "$TOKEN_PROBE_REJECTED" ] \
  && ENV_ARGS+=("-e" "CLAUDE_DOCKER_REJECTED_TOKENS=$TOKEN_PROBE_REJECTED")

# -t only when attached to a terminal. A headless launch (`-- -p "..."` from a
# script or an orchestrating agent) has no TTY, and docker refuses -t without
# one: "cannot attach stdin to a TTY-enabled container because stdin is not a
# terminal". Interactive launches are unchanged.
DOCKER_TTY_FLAGS=-i
if [ -t 0 ] && [ -t 1 ]; then
  DOCKER_TTY_FLAGS=-it
fi

# Run as uid/gid 1000 (the image's `claude` user), never root: as root, every
# file a box wrote through a /mnt/c bind mount landed in drvfs metadata as
# uid 0 / mode 0744, so the WSL user (uid 1000) could neither run nor edit it.
# Fixed rather than "$(id -u)": the image's home, the named volumes and the
# pre-built SDKs under /opt are owned by 1000. No capability is added back —
# DAC_OVERRIDE/FOWNER existed only so root could write files it didn't own,
# and a non-root process gets no effective capabilities anyway.
# Last, so nothing between registering and launching can abort the launch and
# a stack outlives no box (the EXIT trap tears it down either way).
# Without --stage, a box whose first workspace has a stack gets stage too
# (spec 0015). It needs what --stage needs; a box without the mailbox or a
# broker setting just goes without, silently.
if [ -z "$STAGE_PROJECT" ] && [ "$WITH_STAGE_LOOKUP" = "1" ] \
   && [ -n "${bus_key:-}" ] && [ -d "$BUS_DIR/$bus_key" ] \
   && [ -n "${CLAUDE_DOCKER_STAGE_BROKER:-}" ]; then
  STAGE_PROJECT=$(stage_lookup "$CLAUDE_DOCKER_STAGE_BROKER" "$BUS_DIR" "${SEEN_PATHS[0]}") \
    && STAGE_AUTO=1 || STAGE_PROJECT=
fi
if [ -n "$STAGE_PROJECT" ]; then
  if stage_start "$CLAUDE_DOCKER_STAGE_BROKER" "$BUS_DIR" "$bus_key" "$STAGE_PROJECT" \
       "$([ "$STAGE_AUTO" = 1 ] && echo auto)"; then
    ENV_ARGS+=("-e" "STAGE_QUEUE=/bus/.stage")
  elif [ "$STAGE_AUTO" != 1 ]; then
    exit 1
  fi
fi

# claude-docker.stage-key is the bus key only on a staged box, empty otherwise:
# the broker keeps a registration alive only while a container carries it
# (spec 0017), so an unstaged box sharing the bus key keeps nothing alive.
docker run --rm "$DOCKER_TTY_FLAGS" \
  --label "claude-docker.box=${CLAUDE_DOCKER_BOX:-}" \
  --label "claude-docker.bus-key=${bus_key:-}" \
  --label "claude-docker.stage-key=${STAGE_KEY:-}" \
  --user "$BOX_UID:$BOX_GID" \
  --security-opt no-new-privileges \
  --cap-drop ALL \
  "${MOUNT_ARGS[@]}" \
  "${ENV_ARGS[@]}" \
  -w "$CWD" \
  "$IMAGE" \
  "${CMD[@]}"

# Closes the group opened under `set -euo pipefail`; see the comment there.
exit
}
