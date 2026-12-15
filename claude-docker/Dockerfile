# Pinned base image (digest pins all arches via the multi-arch index).
# Bump with: docker buildx imagetools inspect ubuntu:26.04 --format '{{.Manifest.Digest}}'
# Ubuntu (not Debian): only ubuntu:26.04 ships git ≥ 2.48 in its main archive,
# needed for the `extensions.relativeWorktrees` repo extension. Rationale and
# alternatives: the relative-worktree layout needs that git version.
FROM ubuntu:26.04@sha256:5e275723f82c67e387ba9e3c24baa0abdcb268917f276a0561c97bef9450d0b4

# pipefail propagates failures in RUN ... | ... — without this, a failed curl
# into tee/sha256sum silently succeeds and the build continues with bad data.
SHELL ["/bin/bash", "-eo", "pipefail", "-c"]

# When bumping a version ARG, also refresh any paired sha256 ARG in the same commit.
# NODE_VERSION format is NodeSource's: <upstream>-1nodesource1.
# Bump with: curl -fsSL https://deb.nodesource.com/node_20.x/dists/nodistro/main/binary-amd64/Packages.gz | gunzip | grep -E '^(Package|Version):' | head -4
ARG NODE_VERSION=20.20.2-1nodesource1
ARG CLAUDE_CODE_VERSION=2.1.341
# Bump with: curl -fsSL https://downloads.claude.ai/claude-code-releases/${CLAUDE_CODE_VERSION}/manifest.json | jq -r '.platforms["linux-x64"].checksum, .platforms["linux-arm64"].checksum'
ARG CLAUDE_CODE_SHA256_X86_64=7ed575937424744e244f16560d71438c1f4e77f3d1487b24d153d2750eb4baaa
ARG CLAUDE_CODE_SHA256_AARCH64=b406fb810df10643416b6699bcab0c64a4bb6c7a766b5c09a591ae0f7d3f6b91
# Policy: only pin versions ≥ 5 days old (loud supply-chain attacks usually get
# yanked within hours; the soak catches those, not quiet/targeted compromises).
ARG OPENSPEC_VERSION=1.3.0
ARG PNPM_VERSION=10.33.2
ARG GLAB_VERSION=1.92.1
ARG GLAB_DEB_SHA256_AMD64=18048e5cb2cbc92eb31d4190852c6da32f6713633cfefc7b3fe00c18806c4f53
ARG GLAB_DEB_SHA256_ARM64=f12a5e5e820b4c0b2803de4136884a90a64918bc3c7fd309f8c5a3ca9455fa8b
ARG UV_VERSION=0.11.8
ARG UV_SHA256_X86_64=56dd1b66701ecb62fe896abb919444e4b83c5e8645cca953e6ddd496ff8a0feb
ARG UV_SHA256_AARCH64=eee8dd658d20e5ac85fec9c2326b6cbc9d83a1eef09ef07433e58698ac849591
# inat (schubergphilis/inat) — pin to the version the host runs; hash from the
# release's SHA256SUMS. No Linux arm64 build is published.
ARG INAT_VERSION=0.9.0
ARG INAT_SHA256_X86_64=8c739542821f468ebe87a3ae4160de31d0fb70f24211bcf1f355b4274802f298

# NodeSource ships Node 20 LTS pinned to upstream releases — Ubuntu's archive
# `nodejs` tracks an older minor and isn't LTS-pinned. `nodistro` is
# NodeSource's distro-independent codename (works on any Debian/Ubuntu).
RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates curl gnupg \
 && install -d -m 0755 /etc/apt/keyrings \
 && curl -fsSL https://deb.nodesource.com/gpgkey/nodesource-repo.gpg.key \
      | gpg --dearmor -o /etc/apt/keyrings/nodesource.gpg \
 && chmod go+r /etc/apt/keyrings/nodesource.gpg \
 && echo "deb [signed-by=/etc/apt/keyrings/nodesource.gpg] https://deb.nodesource.com/node_20.x nodistro main" \
      > /etc/apt/sources.list.d/nodesource.list \
 && apt-get update \
 && apt-get install -y --no-install-recommends \
      "nodejs=${NODE_VERSION}" \
      git \
      git-lfs \
      tmux \
      ncurses-term \
      jq \
      less \
      openssh-client \
      unzip \
      xz-utils \
 && git lfs install --system \
 && rm -rf /var/lib/apt/lists/*

# GitHub CLI (keyring fetched at build; TODO: commit the keyring to the repo)
RUN install -d -m 0755 /etc/apt/keyrings \
 && curl -fsSL https://cli.github.com/packages/githubcli-archive-keyring.gpg \
      | tee /etc/apt/keyrings/githubcli-archive-keyring.gpg > /dev/null \
 && chmod go+r /etc/apt/keyrings/githubcli-archive-keyring.gpg \
 && echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main" \
      > /etc/apt/sources.list.d/github-cli.list \
 && apt-get update \
 && apt-get install -y --no-install-recommends gh \
 && rm -rf /var/lib/apt/lists/*

# GitLab CLI (glab) — pinned version + sha256 verify
RUN ARCH=$(dpkg --print-architecture); \
    case "$ARCH" in \
      amd64) SHA="${GLAB_DEB_SHA256_AMD64}" ;; \
      arm64) SHA="${GLAB_DEB_SHA256_ARM64}" ;; \
      *) echo "Unsupported arch for glab: $ARCH" >&2; exit 1 ;; \
    esac; \
    curl -fsSL "https://gitlab.com/gitlab-org/cli/-/releases/v${GLAB_VERSION}/downloads/glab_${GLAB_VERSION}_linux_${ARCH}.deb" \
      -o /tmp/glab.deb \
 && echo "${SHA}  /tmp/glab.deb" | sha256sum -c - \
 && apt-get install -y --no-install-recommends /tmp/glab.deb \
 && rm /tmp/glab.deb

# uv (Astral) — pinned version + sha256 verify; uvx ships in the same archive.
# gnu variant: ubuntu is glibc; musl would silently fail at runtime.
# Hash pinned in ARG (not fetched from .sha256 sidecar) so a CDN swap is caught
# at build time — same trust model as the glab block above.
RUN set -e; ARCH=$(uname -m); \
    case "$ARCH" in \
      x86_64)  SHA="${UV_SHA256_X86_64}" ;; \
      aarch64) SHA="${UV_SHA256_AARCH64}" ;; \
      *) echo "Unsupported arch: $ARCH" >&2; exit 1 ;; \
    esac; \
    curl -fsSL "https://github.com/astral-sh/uv/releases/download/${UV_VERSION}/uv-${ARCH}-unknown-linux-gnu.tar.gz" \
      -o /tmp/uv.tar.gz \
 && echo "${SHA}  /tmp/uv.tar.gz" | sha256sum -c - \
 && mkdir -p /tmp/uv \
 && tar -xzf /tmp/uv.tar.gz -C /tmp/uv \
 && install -m 0755 "/tmp/uv/uv-${ARCH}-unknown-linux-gnu/uv" /usr/local/bin/uv \
 && install -m 0755 "/tmp/uv/uv-${ARCH}-unknown-linux-gnu/uvx" /usr/local/bin/uvx \
 && rm -rf /tmp/uv /tmp/uv.tar.gz

# inat — static binary from the public GitHub release, sha256 pinned in ARG
# like uv. It shells out to git, so the --gh/--glab/--ado credential helpers
# cover its fetches. x86_64 only: other arches build without it (spec 0020).
RUN set -e; ARCH=$(uname -m); \
    if [ "$ARCH" != x86_64 ]; then echo "inat: no Linux build for $ARCH, skipped"; exit 0; fi; \
    N="inat-${INAT_VERSION}-x86_64-unknown-linux-gnu"; \
    curl -fsSL "https://github.com/schubergphilis/inat/releases/download/v${INAT_VERSION}/${N}.tar.gz" \
      -o /tmp/inat.tar.gz \
 && echo "${INAT_SHA256_X86_64}  /tmp/inat.tar.gz" | sha256sum -c - \
 && tar -xzf /tmp/inat.tar.gz -C /tmp \
 && install -m 0755 "/tmp/${N}/inat" /usr/local/bin/inat \
 && rm -rf "/tmp/${N}" /tmp/inat.tar.gz

# claude-code — native binary, Anthropic's recommended install path.
# Replicates the download+verify steps of claude.ai/install.sh without
# running the binary's `install` bootstrap. Manifest at
# downloads.claude.ai/.../<ver>/manifest.json carries per-platform sha256s;
# refresh both SHA256 ARGs in the same commit as the version bump. Ubuntu
# base is glibc, so we use linux-x64 / linux-arm64 (not the -musl variants).
#
# Installed under /opt so it survives the claude-code-root named volume
# masking $HOME (/home/claude) at runtime (same rationale as the
# feature trees under /opt). The native binary self-checks for itself at
# ~/.local/bin/claude (the launcher path it would normally create via
# `claude install`) — wiring that symlink up in the image's home would be
# masked on every bump, so the entrypoint creates it at container start
# instead.
RUN set -e; ARCH=$(uname -m); \
    case "$ARCH" in \
      x86_64)  PLATFORM=linux-x64;   SHA="${CLAUDE_CODE_SHA256_X86_64}" ;; \
      aarch64) PLATFORM=linux-arm64; SHA="${CLAUDE_CODE_SHA256_AARCH64}" ;; \
      *) echo "Unsupported arch for claude-code: $ARCH" >&2; exit 1 ;; \
    esac; \
    mkdir -p /opt/claude-code \
 && curl -fsSL "https://downloads.claude.ai/claude-code-releases/${CLAUDE_CODE_VERSION}/${PLATFORM}/claude" \
      -o /opt/claude-code/claude \
 && echo "${SHA}  /opt/claude-code/claude" | sha256sum -c - \
 && chmod 0755 /opt/claude-code/claude \
 && ln -s /opt/claude-code/claude /usr/local/bin/claude

# npm-backed CLIs — pinned versions. Trust = npm's signed dist.integrity;
# run `npm audit signatures <pkg>@<ver>` when bumping.
# --ignore-scripts blocks lifecycle hooks for every package + transitive dep
# (hard security boundary, kept on). claude-code itself is no longer here:
# it ships as a native binary above, downloaded straight from Anthropic with
# a pinned sha256 — the npm route was a wrapper around the same binary.
RUN npm install -g --ignore-scripts \
      "@fission-ai/openspec@${OPENSPEC_VERSION}" \
      "pnpm@${PNPM_VERSION}"

# Put ~/.local/bin on PATH so user-space installs land on PATH for every
# process in the container — including non-interactive `bash -c` subprocesses
# spawned by Claude's Bash tool, which do NOT source ~/.bashrc. Files under
# ~/.local survive across runs via the claude-code-root named volume, so
# `uv tool install <pkg>` (or `pipx install <pkg>`) inside a container becomes
# a persistent user-space install. NPM_CONFIG_PREFIX does the same for
# `npm install -g`: the runtime user can't write /usr, so global npm installs
# land in ~/.local too. Set after the build-time `npm install -g` above, which
# runs as root and still targets /usr.
ENV PATH=/home/claude/.local/bin:$PATH \
    NPM_CONFIG_PREFIX=/home/claude/.local

# Plain `tmux` mode swallows Shift+Enter so Claude's prompt sees only Enter,
# forcing users to type `\` for a literal newline. `always` is required
# (not `on`) because Claude does not send the kitty activation request that
# `on` waits for — see claude-code#26629. /etc/tmux.conf, not
# ~/.tmux.conf, because $HOME is masked by the claude-code-root named
# volume at runtime. Harmless under tmux -CC: iTerm2 control mode bypasses
# tmux's input layer. Placed after npm install so edits don't invalidate
# the heavy uv / glab / npm download layers above.
RUN cat > /etc/tmux.conf <<'EOF'
set -s extended-keys always
set -as terminal-features "*:extkeys"
EOF

# claude-docker-entrypoint: installs per-host git credential helpers at
# container start, so in-container `git` can clone private HTTPS repos against
# hosts the matching --gh/--glab/--ado flag is already authorising. The runtime
# user can't write /etc/gitconfig, so the system config includes
# /tmp/claude-docker-gitconfig and the entrypoint writes that file instead
# (container writable layer, discarded on `docker run --rm` exit) — never the
# named volume's $HOME. A missing include file is silently skipped by git.
# See specs/CURRENT.md.
# Placed after the tmux conf so edits here don't invalidate heavier
# upstream layers (apt/npm/glab/uv).
COPY entrypoint.sh /usr/local/bin/claude-docker-entrypoint
RUN chmod +x /usr/local/bin/claude-docker-entrypoint \
 && git config --system include.path /tmp/claude-docker-gitconfig

# claude-docker-features: what this box holds (spec 0014). Every tool beyond
# this base is a feature under features/, composed per box by run.sh, which
# passes the catalog and this box's set as env at launch so neither can go
# stale in an image.
RUN cat > /usr/local/bin/claude-docker-features <<'EOF'
#!/bin/sh
# Prints the feature catalog and the features this box holds (spec 0014).
if [ -z "${CLAUDE_DOCKER_FEATURE_CATALOG+x}" ]; then
  catalog='unknown (launched without run.sh)'
else
  catalog=${CLAUDE_DOCKER_FEATURE_CATALOG:-none}
fi
if [ -z "${CLAUDE_DOCKER_FEATURES+x}" ]; then
  held='unknown (launched without run.sh)'
else
  held=${CLAUDE_DOCKER_FEATURES:-none}
fi
echo "catalog: $catalog"
echo "this box: $held"
echo "A tool in the catalog but missing here needs a relaunch with --with <feature>; a tool not in the catalog is a request to the tooling box (cd-tools)."
EOF
RUN chmod 0755 /usr/local/bin/claude-docker-features

# DISABLE_AUTOUPDATER=1 keeps the pinned CLAUDE_CODE_VERSION authoritative —
# without it, claude auto-replaces itself at runtime, defeating the
# --ignore-scripts supply-chain pinning above. Bump the image to upgrade.
ENV CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS=1 \
    DISABLE_AUTOUPDATER=1 \
    IS_SANDBOX=1 \
    LANG=C.UTF-8 \
    LC_ALL=C.UTF-8

# Runtime user: uid/gid 1000, named claude, HOME /home/claude. uid 1000 is
# the WSL login user, so files a box writes through a /mnt/c bind mount carry
# that user's uid in drvfs metadata. As root they carried uid 0 / mode 0744,
# which the WSL user could neither run nor edit. run.sh also passes
# `--user 1000:1000`; the USER line covers a bare `docker run` of the image.
# The base image already has uid 1000 as `ubuntu`, so it is renamed rather
# than a second user being added.
#
# Not widened: no sudo, no setuid binaries, no root-then-drop entrypoint (that
# would need SETUID/SETGID at start). The process is unprivileged from exec on,
# and still runs under --cap-drop ALL + no-new-privileges, IS_SANDBOX=1.
#
# The home dirs are pre-created with the user's ownership because Docker copies
# image content, ownership included, into an empty named volume on first mount,
# and because runc creates a missing mountpoint parent as root. Without
# them, the first `--tmpfs ~/.config/gh` or `--aws` mount would leave
# ~/.config or ~/.aws root-owned and unwritable to the user.
#
# /root becomes a symlink to /home/claude so absolute /root/... paths recorded
# by earlier root-run boxes keep resolving: plugin install paths in
# ~/.claude/plugins, uv venv and tool shebangs, and hook commands in older
# settings.docker.json copies. Last in the file because every RUN above runs as
# root with HOME=/root; doing this earlier would leave root-owned build caches
# under /home/claude.
RUN if [ "$(getent passwd 1000 | cut -d: -f1)" = ubuntu ]; then \
      usermod --login claude --home /home/claude --move-home ubuntu \
   && groupmod --new-name claude ubuntu; \
    else \
      useradd --uid 1000 --user-group --create-home --home-dir /home/claude --shell /bin/bash claude; \
    fi \
 && [ "$(id -u claude)" = 1000 ] && [ "$(id -g claude)" = 1000 ] \
 && install -d -o 1000 -g 1000 -m 0755 \
      /home/claude/.claude \
      /home/claude/.config \
      /home/claude/.config/gh \
      /home/claude/.config/glab-cli \
      /home/claude/.config/ai-transcribe \
      /home/claude/.aws \
      /home/claude/.terraform.d \
      /home/claude/.azure \
      /home/claude/.azure/azuredevops \
      /home/claude/.azure-devops \
      /home/claude/.local \
      /home/claude/.local/bin \
      /home/claude/.venvs \
      /home/claude/.inat \
      /home/claude/.inat/rules \
 && rm -rf /root \
 && ln -s /home/claude /root

USER 1000:1000

WORKDIR /workspaces

ENTRYPOINT ["/usr/local/bin/claude-docker-entrypoint"]
CMD ["claude"]
