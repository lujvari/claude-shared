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
ARG CLAUDE_CODE_VERSION=2.1.325
# Bump with: curl -fsSL https://downloads.claude.ai/claude-code-releases/${CLAUDE_CODE_VERSION}/manifest.json | jq -r '.platforms["linux-x64"].checksum, .platforms["linux-arm64"].checksum'
ARG CLAUDE_CODE_SHA256_X86_64=0dc4f4a9a165fc60746d7ae8489712e5fc352f1e7ad4eb22e7141bd0812eb0cf
ARG CLAUDE_CODE_SHA256_AARCH64=7b6e484b1989a5a14a4b354709ccc8672518a3ec5b9ccd7981fc6254327fde67
# Policy: only pin versions ≥ 5 days old (loud supply-chain attacks usually get
# yanked within hours; the soak catches those, not quiet/targeted compromises).
ARG OPENSPEC_VERSION=1.3.0
ARG PNPM_VERSION=10.33.2
ARG GLAB_VERSION=1.92.1
ARG GLAB_DEB_SHA256_AMD64=18048e5cb2cbc92eb31d4190852c6da32f6713633cfefc7b3fe00c18806c4f53
ARG GLAB_DEB_SHA256_ARM64=f12a5e5e820b4c0b2803de4136884a90a64918bc3c7fd309f8c5a3ca9455fa8b
ARG AWSCLI_VERSION=2.34.31
ARG AWSCLI_SHA256_X86_64=d1540db414d48650c87cea7e2b585368b864d2be5fc4034f9af3b1e3dc2f678a
ARG AWSCLI_SHA256_AARCH64=932ff651397d5c56f78987fcdf736dfc62c2a32ed2c0e9c9ae96e9a7ff1e85ea
ARG UV_VERSION=0.11.8
ARG UV_SHA256_X86_64=56dd1b66701ecb62fe896abb919444e4b83c5e8645cca953e6ddd496ff8a0feb
ARG UV_SHA256_AARCH64=eee8dd658d20e5ac85fec9c2326b6cbc9d83a1eef09ef07433e58698ac849591
# inat (schubergphilis/inat) — pin to the version the host runs; hash from the
# release's SHA256SUMS. No Linux arm64 build is published.
ARG INAT_VERSION=0.9.0
ARG INAT_SHA256_X86_64=8c739542821f468ebe87a3ae4160de31d0fb70f24211bcf1f355b4274802f298
ARG TFENV_VERSION=3.0.0
ARG TFENV_SHA256=463132e45a211fa3faf85e62fdfaa9bb746343ff1954ccbad91cae743df3b648
ARG TOFUENV_VERSION=1.0.7
ARG TOFUENV_SHA256=047c6a01a0d4c7ded2cf126ae1e891bb3479b2544ec2d2f0d3951de2d08f6c7d
ARG ANDROID_CMDLINE_TOOLS_VERSION=11076708
ARG ANDROID_CMDLINE_TOOLS_SHA256=2d2d50857e4eb553af5a6dc3ad507a17adf43d115264b1afc116f95c92e5e258
ARG GRADLE_VERSION=8.10
ARG GRADLE_SHA256=5b9c5eb3f9fc2c94abaea57d90bd78747ca117ddbbf96c859d3741181a12bf2a
# Flutter — pinned stable. The official versioned tarball is x86_64-ONLY (Flutter
# ships no arm64 Linux archive), so the sha pins only that arch; aarch64 falls
# back to a git clone at the same tag (see the Flutter block below). Bump with:
#   curl -fsSL https://storage.googleapis.com/flutter_infra_release/releases/releases_linux.json \
#     | jq -r '.releases[] | select(.version=="'"$FLUTTER_VERSION"'" and .channel=="stable") | .sha256'
# 3.44.9 ships Dart 3.12.2 (RingRecipe's supabase_flutter ^2.5 floors Dart 3.3).
ARG FLUTTER_VERSION=3.44.9
ARG FLUTTER_SHA256_X86_64=a9120fa4a01048bdef438ddc3a2d4b7389662ea98a95db86eeaf10382bc4efcb
# Chrome for Testing — headless browser for `flutter test --platform chrome` and
# web runs. Ubuntu 26.04 ships no usable `chromium` (the archive package is a
# snap-transitional that needs snapd), and `google-chrome-stable` drags in
# systemd-sysv/wget/perl; the CfT tarball is a lean, pinnable, snap-free build.
# x86_64-only (Google publishes no arm64 CfT Linux build). Bump + get the sha:
#   V=<ver>; curl -fsSL https://storage.googleapis.com/chrome-for-testing-public/$V/linux64/chrome-linux64.zip | sha256sum
# Bump playwright-requirements.txt with it: Python Playwright drives this
# browser and must target the same Chromium major.
ARG CHROME_FOR_TESTING_VERSION=151.0.7922.77
ARG CHROME_FOR_TESTING_SHA256_X86_64=60a324a6e1d27b20f2035a2cdaf71641a739fe1f5571f63794773225820bce8a
# chromedriver — pinned to the SAME CfT release as the browser above, so the
# driver can never drift off Chrome's major version (the usual way a chromedriver
# setup rots). Required by `flutter drive` for web integration_test targets;
# without it a project's integration_test/ suite cannot run in this sandbox at
# all. Bump alongside CHROME_FOR_TESTING_VERSION + get the sha:
#   V=<ver>; curl -fsSL https://storage.googleapis.com/chrome-for-testing-public/$V/linux64/chromedriver-linux64.zip | sha256sum
ARG CHROMEDRIVER_SHA256_X86_64=65dca829d176845f864b794be1ecdd31e855f14ca9fa1eb93b2d1c0e7242abdd
# .NET SDK 8 + 9 + 10 — all three are needed, not just the newest: the SBP.*
# suite mixes `net8.0`, `net9.0` and `net10.0` targets (SBP.DataChecks is on 10),
# and an SDK can only build target frameworks it knows, so SDK 8 alone fails
# restore on SBP.SIVI / SBP.BNP.WS13 with NETSDK1045
# (which `dotnet list package --vulnerable` reports as an *empty* result, not an
# error — a silent false-clean). Pinned + sha512 verified; Microsoft publishes
# sha512 (not sha256) for these tarballs. Bump + get the hashes with:
#   C=9.0; I=https://builds.dotnet.microsoft.com/dotnet/release-metadata/releases-index.json
#   R=$(curl -fsSL $I | jq -r '.["releases-index"][]|select(.["channel-version"]=="'$C'")|.["releases.json"]')
#   curl -fsSL $R | jq -r '.releases[0].sdk | .version, (.files[]|select(.name|endswith("-linux-x64.tar.gz") or endswith("-linux-arm64.tar.gz"))|"\(.name) \(.hash)")'
ARG DOTNET_SDK_8_VERSION=8.0.428
ARG DOTNET_SDK_8_SHA512_X86_64=33212bb99a2bf003973d41106c7e8fe94208a12958ff601d4a476be379403c85a7dc9183a6ec64dfb44ded7102965be09f35add1758e68e9251bae7891d7b7bf
ARG DOTNET_SDK_8_SHA512_AARCH64=bcc10091e404baaec01d538be8bd7125a33a8338594a6a795b1036128ace747a450d3f1482f16210b6a7ee937b911488676109156ec2c905ce31030badb1b0f2
ARG DOTNET_SDK_9_VERSION=9.0.318
ARG DOTNET_SDK_9_SHA512_X86_64=e8685293a3512178e0de1bb3c1663e31fdf9d761af705094bf833cc1ff6b9a18c543aa4141f0216503c98039c719585a6d32905b0bbb3279e93b7e7616e047c3
ARG DOTNET_SDK_9_SHA512_AARCH64=f9c957867bddea8f82ec0459432ce7ddff8fafc846537b8003eb9f239d9c2e38586031a15954e74691c5a8cf5b3ab125d99bca85c74ca45dc8745071ca81e7ff
ARG DOTNET_SDK_10_VERSION=10.0.404
ARG DOTNET_SDK_10_SHA512_X86_64=577d0eb17fec33d029104c5c63a1ab0accc3e28776274abef2218dbac5af18d2109b5406d26b31d76f5c245215e3ba0926a94c20246c672c41847c9e1eb1dc50
ARG DOTNET_SDK_10_SHA512_AARCH64=3533a3869da219cac45c567aadac3d8e96cdf1c6a04fe1c1d5fdeefea5d45af8424488f0144730d11b4a751f7ad546fb11e4c2b2725cd8401efee726711f8f11
# Go toolchain, a base-image exception like Flutter and .NET (see
# specs/CURRENT.md): Go projects' pre-commit hooks run go vet / staticcheck /
# go test from Claude's Bash tool. Bump + get the hashes with:
#   curl -fsSL 'https://go.dev/dl/?mode=json' | jq -r '.[0] | .version, (.files[]|select(.os=="linux" and .kind=="archive" and (.arch=="amd64" or .arch=="arm64"))|"\(.arch) \(.sha256)")'
ARG GO_VERSION=1.27.3
ARG GO_SHA256_X86_64=65efbc80fdc1fa2cd2631cad5b481777a68e8725f34e89f50fc6ac714e379b40
ARG GO_SHA256_AARCH64=a06e99309dbcbdca1a8ccd2282c3ee146e55930886e26b4f1193269587165f49
# ICU runtime for .NET globalization. Versioned package name tracks the base
# image (26.04/resolute ships libicu78); bump alongside the FROM digest — a
# wrong name fails the build loudly, which is the intent. `libicu-dev` would
# also work but drags in icu-devtools + libc6-dev for headers nothing uses.
ARG ICU_PACKAGE=libicu78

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

# AWS CLI v2 — pinned version + sha256 verify
RUN set -e; ARCH=$(uname -m); \
    case "$ARCH" in \
      x86_64)  SHA="${AWSCLI_SHA256_X86_64}" ;; \
      aarch64) SHA="${AWSCLI_SHA256_AARCH64}" ;; \
      *) echo "Unsupported arch: $ARCH" >&2; exit 1 ;; \
    esac; \
    curl -fsSL "https://awscli.amazonaws.com/awscli-exe-linux-${ARCH}-${AWSCLI_VERSION}.zip" -o /tmp/awscli.zip \
 && echo "${SHA}  /tmp/awscli.zip" | sha256sum -c - \
 && unzip -q /tmp/awscli.zip -d /tmp \
 && /tmp/aws/install \
 && rm -rf /tmp/aws /tmp/awscli.zip

# uv (Astral) — pinned version + sha256 verify; uvx ships in the same archive.
# gnu variant: ubuntu is glibc; musl would silently fail at runtime.
# Hash pinned in ARG (not fetched from .sha256 sidecar) so a CDN swap is caught
# at build time — same trust model as the AWS CLI block above.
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
# masking $HOME (/home/claude) at runtime (same rationale as
# tfenv/gradle/tofuenv). The native binary self-checks for itself at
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

# tfenv — pure-bash terraform version manager. Arch-independent (just
# bash scripts), so a single sha256 covers amd64 and arm64. We deliberately
# ship NO terraform binary; the project's `.terraform-version` (or an
# interactive `tfenv install <v>`) fetches the right version from
# releases.hashicorp.com at runtime, in the same runtime-fetch class as
# `pnpm dlx`/`uvx`. Installed under /opt (not $HOME) so image-level
# version bumps aren't shadowed by the claude-code-root named volume.
# Owned by the runtime user (uid 1000): `tfenv install` writes versions/
# inside the tfenv tree. Same for tofuenv, Flutter and the Android SDK below.
# Placed after the heavier npm install so a tfenv version bump doesn't
# invalidate that layer's cache (tfenv pins move far less often than the
# claude-code, openspec and pnpm pins above).
RUN curl -fsSL "https://github.com/tfutils/tfenv/archive/refs/tags/v${TFENV_VERSION}.tar.gz" \
      -o /tmp/tfenv.tar.gz \
 && echo "${TFENV_SHA256}  /tmp/tfenv.tar.gz" | sha256sum -c - \
 && mkdir -p /opt/tfenv \
 && tar -xzf /tmp/tfenv.tar.gz -C /opt/tfenv --strip-components=1 \
 && chown -R 1000:1000 /opt/tfenv \
 && ln -s /opt/tfenv/bin/tfenv /usr/local/bin/tfenv \
 && ln -s /opt/tfenv/bin/terraform /usr/local/bin/terraform \
 && rm /tmp/tfenv.tar.gz

# tofuenv — OpenTofu version manager. Same rationale as tfenv above:
# pure-bash, arch-independent, ship NO tofu binary version (projects pin
# their own via .opentofu-version). Installed under /opt for the same
# upgrade-cleanliness reason — anything under $HOME would be frozen by the
# claude-code-root named volume on first run.
RUN curl -fsSL "https://github.com/tofuutils/tofuenv/archive/refs/tags/v${TOFUENV_VERSION}.tar.gz" \
      -o /tmp/tofuenv.tar.gz \
 && echo "${TOFUENV_SHA256}  /tmp/tofuenv.tar.gz" | sha256sum -c - \
 && mkdir -p /opt/tofuenv \
 && tar -xzf /tmp/tofuenv.tar.gz -C /opt/tofuenv --strip-components=1 \
 && chown -R 1000:1000 /opt/tofuenv \
 && ln -s /opt/tofuenv/bin/tofuenv /usr/local/bin/tofuenv \
 && ln -s /opt/tofuenv/bin/tofu /usr/local/bin/tofu \
 && rm /tmp/tofuenv.tar.gz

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

# Azure CLI — Microsoft's apt repo. Same trust model as the `gh` block above:
# keyring fetched at build, repo pinned by signed-by. No version pin (matches
# `gh`); MS publishes only the latest in this repo, so rebuilds track upstream.
# Suite is pinned to `noble` (Ubuntu 24.04 LTS) because MS does not yet ship a
# suite for `resolute` (26.04 dev branch); the noble package is glibc-compatible
# on 26.04 and is what MS's `aka.ms/InstallAzureCLIDeb` installer falls back to
# for unsupported releases. Bump the AZ_DIST suite when MS adds a 26.04 suite.
# Why baked in (not `uv tool install azure-cli`): PyPI's azure-cli is frozen at
# 2.0.67 (2018); MS only ships current `az` via apt/yum/MSI. `--ado` controls
# credential forwarding (AZURE_DEVOPS_EXT_PAT); `az` itself is always present
# for parity with `aws`/`gh`/`glab`.
ARG AZ_DIST=noble
RUN install -d -m 0755 /etc/apt/keyrings \
 && curl -fsSL https://packages.microsoft.com/keys/microsoft.asc \
      | gpg --dearmor -o /etc/apt/keyrings/microsoft.gpg \
 && chmod go+r /etc/apt/keyrings/microsoft.gpg \
 && echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/microsoft.gpg] https://packages.microsoft.com/repos/azure-cli/ ${AZ_DIST} main" \
      > /etc/apt/sources.list.d/azure-cli.list \
 && apt-get update \
 && apt-get install -y --no-install-recommends azure-cli \
 && rm -rf /var/lib/apt/lists/*

# OpenJDK 17 (headless) — Android Gradle Plugin 8.x requires JDK 17. Headless
# is sufficient: no AWT/Swing in a CLI build. Same apt trust model as the
# Ubuntu base; no third-party repo.
RUN apt-get update \
 && apt-get install -y --no-install-recommends openjdk-17-jdk-headless \
 && rm -rf /var/lib/apt/lists/*

# Gradle 8.10 — pinned. Projects pin their own version via
# gradle-wrapper.properties (the wrapper downloads on first run); the system
# gradle is for bootstrapping new projects (`gradle wrapper --gradle-version
# X.Y`) and for environments where wrapper download is blocked. Installed
# under /opt to survive the claude-code-root named volume (same rationale as
# tfenv/tofuenv above). Stays root-owned: gradle never writes to its own
# install tree (its caches live in ~/.gradle). Hash matches
# services.gradle.org/distributions/gradle-${GRADLE_VERSION}-bin.zip.sha256.
RUN curl -fsSL "https://services.gradle.org/distributions/gradle-${GRADLE_VERSION}-bin.zip" \
      -o /tmp/gradle.zip \
 && echo "${GRADLE_SHA256}  /tmp/gradle.zip" | sha256sum -c - \
 && unzip -q /tmp/gradle.zip -d /opt \
 && rm /tmp/gradle.zip

# Android SDK — cmdline-tools (sdkmanager) + platform-tools + Android 34
# platform + Build-Tools 34.0.0. Layout follows Google's
# `cmdline-tools/latest/` convention so sdkmanager finds itself; the zip
# unpacks into `cmdline-tools/`, which we rename to `latest`. Licenses
# accepted at build time so first-time `gradlew assembleDebug` doesn't
# prompt. Installed under /opt for the same upgrade-cleanliness reason as
# tfenv/gradle — anything under $HOME would be frozen by the
# claude-code-root named volume on first run. Owned by the runtime user
# (uid 1000) because the Android Gradle Plugin installs missing SDK
# components into ANDROID_HOME on demand.
#
# Platform + Build-Tools versions track Android API level; bump them in
# step. Three SDK packages cost ~500 MB image-side; that's the price of
# building Android locally without an Android Studio install. Gradle
# dependency cache (~/.gradle) is per-project and lives in the
# claude-code-root named volume, so it persists across container runs.
#
# Licenses are accepted via `printf 'y\n%.0s' $(seq 1 50)`, NOT `yes |`:
# under the Dockerfile's `SHELL [..., -eo, pipefail]`, `yes` getting
# SIGPIPE when sdkmanager closes stdin yields exit 141 and fails the
# RUN. printf streams a fixed number of acks and exits clean. 50 covers
# the current ~6 EULAs with headroom; bump if a future SDK adds more.
ENV ANDROID_HOME=/opt/android-sdk \
    ANDROID_SDK_ROOT=/opt/android-sdk
RUN curl -fsSL "https://dl.google.com/android/repository/commandlinetools-linux-${ANDROID_CMDLINE_TOOLS_VERSION}_latest.zip" \
      -o /tmp/cmdline-tools.zip \
 && echo "${ANDROID_CMDLINE_TOOLS_SHA256}  /tmp/cmdline-tools.zip" | sha256sum -c - \
 && mkdir -p "${ANDROID_HOME}/cmdline-tools" \
 && unzip -q /tmp/cmdline-tools.zip -d "${ANDROID_HOME}/cmdline-tools" \
 && mv "${ANDROID_HOME}/cmdline-tools/cmdline-tools" "${ANDROID_HOME}/cmdline-tools/latest" \
 && rm /tmp/cmdline-tools.zip \
 && printf 'y\n%.0s' $(seq 1 50) | "${ANDROID_HOME}/cmdline-tools/latest/bin/sdkmanager" --licenses > /dev/null \
 && "${ANDROID_HOME}/cmdline-tools/latest/bin/sdkmanager" \
      "platform-tools" \
      "platforms;android-34" \
      "build-tools;34.0.0" > /dev/null \
 && chown -R 1000:1000 "${ANDROID_HOME}"

ENV PATH=${ANDROID_HOME}/cmdline-tools/latest/bin:${ANDROID_HOME}/platform-tools:/opt/gradle-${GRADLE_VERSION}/bin:${PATH}

# Flutter SDK (web-first). x86_64 uses the pinned, checksum-verified stable
# tarball (.tar.xz — hence the xz-utils in the base apt block); aarch64 falls
# back to a shallow git clone at the same tag, since Flutter publishes no arm64
# Linux tarball. Installed under /opt so the claude-code-root named volume
# doesn't mask it at runtime (same rationale as tfenv/gradle/android-sdk).
# Owned by the runtime user (uid 1000): the flutter tool takes a lock on, and
# refreshes stamps in, bin/cache inside the SDK on every run.
# safe.directory is set --system (persists in /etc/gitconfig; a ~/.gitconfig
# entry would be masked by the volume) so Flutter's internal git calls — it reads
# its own version from the SDK's git checkout, so .git must stay — never trip
# dubious-ownership. We enable web (default-on in 3.x, so it survives the masked
# home config) and `precache --web --universal` at BUILD so a fresh,
# egress-limited sandbox never downloads engine artifacts at first run, then
# prune the android/ios engine artifacts the stable tarball bundles (~0.8 GB):
# this image is web-first and the bundled Android toolchain is a bonus, not a
# target.
RUN set -e; ARCH=$(uname -m); \
    case "$ARCH" in \
      x86_64) \
        curl -fsSL "https://storage.googleapis.com/flutter_infra_release/releases/stable/linux/flutter_linux_${FLUTTER_VERSION}-stable.tar.xz" \
          -o /tmp/flutter.tar.xz \
     && echo "${FLUTTER_SHA256_X86_64}  /tmp/flutter.tar.xz" | sha256sum -c - \
     && tar -xJf /tmp/flutter.tar.xz -C /opt \
     && rm /tmp/flutter.tar.xz ;; \
      aarch64) \
        git clone --depth 1 --branch "${FLUTTER_VERSION}" \
          https://github.com/flutter/flutter.git /opt/flutter ;; \
      *) echo "Unsupported arch for flutter: $ARCH" >&2; exit 1 ;; \
    esac \
 && git config --system --add safe.directory /opt/flutter \
 && /opt/flutter/bin/flutter config --no-analytics --enable-web > /dev/null \
 && /opt/flutter/bin/flutter precache --web --universal \
 && rm -rf /opt/flutter/bin/cache/artifacts/engine/android-* \
           /opt/flutter/bin/cache/artifacts/engine/ios* \
 && chown -R 1000:1000 /opt/flutter

# Chrome runtime libraries for the headless Chrome for Testing binary below.
# Exactly the shared objects `ldd chrome` reports as NEEDED, plus libnss3/libnspr4
# (Chrome dlopens NSS, so ldd misses them) and fonts-liberation so headless
# rendering has a font. --no-install-recommends keeps it to the closure; far
# leaner than google-chrome-stable, which also pulls systemd-sysv/wget/perl.
RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      libx11-6 libxcomposite1 libxdamage1 libxext6 libxfixes3 libxrandr2 \
      libasound2t64 libatk1.0-0t64 libatk-bridge2.0-0t64 libatspi2.0-0t64 \
      libcairo2 libcups2t64 libdbus-1-3 libgbm1 libglib2.0-0t64 \
      libpango-1.0-0 libxcb1 libxkbcommon0 libnss3 libnspr4 fonts-liberation \
 && rm -rf /var/lib/apt/lists/*

# Chrome for Testing — pinned + sha256 verify; x86_64-only (Google ships no
# arm64 CfT Linux build), so on other arches we skip it and `flutter build web`
# still works — only the browser-device test/run path is unavailable there.
# Installed under /opt so the claude-code-root named volume doesn't mask it.
# CHROME_EXECUTABLE (set in the ENV below) points at a wrapper that forces
# --no-sandbox: Chrome's namespace sandbox needs user namespaces, which Docker's
# default seccomp profile denies under --cap-drop ALL, and its setuid-helper
# fallback is ruled out here (no setuid binaries, no-new-privileges). --no-sandbox
# is safe because the container itself is the security boundary.
# The matching chromedriver is installed in the same layer and symlinked onto
# PATH. `google-chrome` is symlinked to the --no-sandbox wrapper too: chromedriver
# launches the browser itself and finds it by searching PATH for that name, so
# without the symlink it would either fail to locate Chrome or start it with the
# namespace sandbox enabled, which cannot initialise in this container.
RUN set -e; ARCH=$(uname -m); \
    if [ "$ARCH" = x86_64 ]; then \
      curl -fsSL "https://storage.googleapis.com/chrome-for-testing-public/${CHROME_FOR_TESTING_VERSION}/linux64/chrome-linux64.zip" \
        -o /tmp/chrome.zip \
   && echo "${CHROME_FOR_TESTING_SHA256_X86_64}  /tmp/chrome.zip" | sha256sum -c - \
   && unzip -q /tmp/chrome.zip -d /opt/chrome \
   && rm /tmp/chrome.zip \
   && printf '#!/bin/sh\nexec /opt/chrome/chrome-linux64/chrome --no-sandbox --disable-dev-shm-usage "$@"\n' \
        > /opt/chrome/chrome-wrapper \
   && chmod +x /opt/chrome/chrome-wrapper \
   && curl -fsSL "https://storage.googleapis.com/chrome-for-testing-public/${CHROME_FOR_TESTING_VERSION}/linux64/chromedriver-linux64.zip" \
        -o /tmp/chromedriver.zip \
   && echo "${CHROMEDRIVER_SHA256_X86_64}  /tmp/chromedriver.zip" | sha256sum -c - \
   && unzip -q /tmp/chromedriver.zip -d /opt/chrome \
   && rm /tmp/chromedriver.zip \
   && ln -s /opt/chrome/chromedriver-linux64/chromedriver /usr/local/bin/chromedriver \
   && ln -s /opt/chrome/chrome-wrapper /usr/local/bin/google-chrome; \
    else \
      echo "Chrome for Testing unavailable for $ARCH; skipping (flutter build web still works)" >&2; \
    fi

# Flutter + Dart on PATH for the runtime user (claude); FLUTTER_ROOT lets the tool
# find its SDK. PUB_CACHE lives under $HOME so package downloads persist in the
# claude-code-root named volume across runs — the SDK itself is baked at /opt,
# not here. CHROME_EXECUTABLE is the --no-sandbox wrapper (absent on non-x86_64,
# where Flutter just reports Chrome as unavailable).
ENV FLUTTER_ROOT=/opt/flutter \
    PUB_CACHE=/home/claude/.pub-cache \
    CHROME_EXECUTABLE=/opt/chrome/chrome-wrapper \
    PATH=/opt/flutter/bin:${PATH}

# .NET SDK 8 + 9 (side-by-side) + the ICU runtime they need.
#
# Why ICU is its own concern: without libicu every single `dotnet` invocation
# dies at startup with a `System.Console.get_OutputEncoding` stack trace that
# names neither ICU nor globalization — the real line, `Couldn't find a valid
# ICU package installed on the system`, is buried. Cost ~35 MB; the alternative
# (DOTNET_SYSTEM_GLOBALIZATION_INVARIANT=1) silently changes culture-sensitive
# behaviour, so culture tests would pass here and fail in CI.
#
# Why the tarball and not dotnet-install.sh: the script's own `tar` step fails
# on a bind-mounted workspace with `Cannot change ownership to uid 2001`, which
# is why per-session hand-installs kept being needed. `--no-same-owner
# --no-same-permissions` is what makes extraction filesystem-independent.
#
# All SDKs unpack into one DOTNET_ROOT: that is .NET's supported side-by-side
# layout (sdk/<ver>/ and shared/<fx>/<ver>/ merge), and it gives runtimes 8, 9
# and 10 as well, so `dotnet test` can execute assemblies for each target.
# With no global.json the newest SDK (10) builds everything; a repo that needs
# an older SDK's behaviour pins it in its own global.json.
#
# Under /opt, not $HOME: the claude-code-root named volume masks $HOME at
# runtime. The NuGet package cache is deliberately left at its default
# (~/.nuget/packages) so downloads DO land in that volume and persist between
# runs; only the SDK itself is baked.
#
# Placed after the Flutter/Chrome blocks so adding it doesn't invalidate any of
# the heavy layers above.
RUN apt-get update \
 && apt-get install -y --no-install-recommends "${ICU_PACKAGE}" \
 && rm -rf /var/lib/apt/lists/*
RUN set -e; ARCH=$(uname -m); \
    case "$ARCH" in \
      x86_64)  RID=linux-x64;   SHA8="${DOTNET_SDK_8_SHA512_X86_64}";  SHA9="${DOTNET_SDK_9_SHA512_X86_64}";  SHA10="${DOTNET_SDK_10_SHA512_X86_64}" ;; \
      aarch64) RID=linux-arm64; SHA8="${DOTNET_SDK_8_SHA512_AARCH64}"; SHA9="${DOTNET_SDK_9_SHA512_AARCH64}"; SHA10="${DOTNET_SDK_10_SHA512_AARCH64}" ;; \
      *) echo "Unsupported arch for .NET SDK: $ARCH" >&2; exit 1 ;; \
    esac; \
    mkdir -p /opt/dotnet; \
    for spec in "${DOTNET_SDK_8_VERSION}:${SHA8}" "${DOTNET_SDK_9_VERSION}:${SHA9}" "${DOTNET_SDK_10_VERSION}:${SHA10}"; do \
      VER="${spec%%:*}"; SHA="${spec##*:}"; \
      curl -fsSL "https://builds.dotnet.microsoft.com/dotnet/Sdk/${VER}/dotnet-sdk-${VER}-${RID}.tar.gz" \
        -o /tmp/dotnet-sdk.tar.gz; \
      echo "${SHA}  /tmp/dotnet-sdk.tar.gz" | sha512sum -c -; \
      tar -xzf /tmp/dotnet-sdk.tar.gz -C /opt/dotnet --no-same-owner --no-same-permissions; \
      rm /tmp/dotnet-sdk.tar.gz; \
    done; \
    ln -s /opt/dotnet/dotnet /usr/local/bin/dotnet

# DOTNET_ROOT is what `dotnet` and MSBuild use to locate the SDK; ~/.dotnet/tools
# is where `dotnet tool install -g` puts shims (inside the named volume, so
# globally-installed tools survive restarts). Telemetry off and NOLOGO on for the
# same reason as elsewhere: no phoning home from a sandbox, and no first-run
# banner polluting agent transcripts.
# EnableSourceControlManagerQueries=false: MSBuild reads env vars as
# properties, and this one skips SourceLink's own .git parser, which rejects
# `extensions.relativeWorktrees` ("Unsupported repository extension") and so
# fails every build in a worktree made with relative paths. Box builds carry no
# commit SHA as a result; release builds come from CI.
ENV DOTNET_ROOT=/opt/dotnet \
    DOTNET_CLI_TELEMETRY_OPTOUT=1 \
    DOTNET_NOLOGO=1 \
    EnableSourceControlManagerQueries=false \
    PATH=/opt/dotnet:/home/claude/.dotnet/tools:${PATH}

# Go toolchain at /usr/local/go.
RUN set -e; ARCH=$(uname -m); \
    case "$ARCH" in \
      x86_64)  GOARCH=amd64; SHA="${GO_SHA256_X86_64}" ;; \
      aarch64) GOARCH=arm64; SHA="${GO_SHA256_AARCH64}" ;; \
      *) echo "Unsupported arch for Go: $ARCH" >&2; exit 1 ;; \
    esac; \
    curl -fsSL "https://go.dev/dl/go${GO_VERSION}.linux-${GOARCH}.tar.gz" -o /tmp/go.tar.gz; \
    echo "${SHA}  /tmp/go.tar.gz" | sha256sum -c -; \
    tar -xzf /tmp/go.tar.gz -C /usr/local --no-same-owner; \
    rm /tmp/go.tar.gz

# On PATH through ENV, not ~/.bashrc: Claude's Bash tool doesn't take PATH from
# the rc file, so a .bashrc-only Go was invisible to agent commits and their
# pre-commit hooks. GOPATH sits in the claude-code-root volume, so `go install`ed
# tools (staticcheck) persist and stay on PATH. No GOROOT: `go` derives it, and
# a stale GOROOT left in a volume's .bashrc would point it at the wrong tree.
ENV GOPATH=/home/claude/go \
    PATH=/usr/local/go/bin:/home/claude/go/bin:${PATH}

# SQL Server tools: go-sqlcmd (`sqlcmd`) to run queries and sqlpackage to
# publish dacpacs, so a box can verify database changes against a SQL Server it
# can reach. go-sqlcmd ships only .tar.bz2 and the image has no bzip2, so
# Python's tarfile unpacks it (no apt layer for one archive). Bump + get the
# hashes with:
#   V=<ver>; for a in amd64 arm64; do curl -fsSL https://github.com/microsoft/go-sqlcmd/releases/download/v$V/sqlcmd-linux-$a.tar.bz2 | sha256sum; done
ARG SQLCMD_VERSION=1.11.0
ARG SQLCMD_SHA256_X86_64=2e41111d2e00782d50b9f8887bf603890af1e85e308708703e4ce27dc3c410e7
ARG SQLCMD_SHA256_AARCH64=9e8540e7d8e6d9941a73846b7cf9bbbe20d20b2abb9b0f0fa43fdc35ea9f157f
RUN set -e; ARCH=$(uname -m); \
    case "$ARCH" in \
      x86_64)  GOARCH=amd64; SHA="${SQLCMD_SHA256_X86_64}" ;; \
      aarch64) GOARCH=arm64; SHA="${SQLCMD_SHA256_AARCH64}" ;; \
      *) echo "Unsupported arch for sqlcmd: $ARCH" >&2; exit 1 ;; \
    esac; \
    curl -fsSL "https://github.com/microsoft/go-sqlcmd/releases/download/v${SQLCMD_VERSION}/sqlcmd-linux-${GOARCH}.tar.bz2" \
      -o /tmp/sqlcmd.tar.bz2; \
    echo "${SHA}  /tmp/sqlcmd.tar.bz2" | sha256sum -c -; \
    python3 -c 'import sys, tarfile; t = tarfile.open(sys.argv[1]); t.extractall(sys.argv[2], members=[t.getmember(n) for n in ("sqlcmd", "NOTICE.md")], filter="data")' \
      /tmp/sqlcmd.tar.bz2 /opt/sqlcmd; \
    rm /tmp/sqlcmd.tar.bz2; \
    ln -s /opt/sqlcmd/sqlcmd /usr/local/bin/sqlcmd

# sqlpackage as a .NET tool under /opt (a `dotnet tool install -g` would land in
# ~/.dotnet/tools, which the home volume masks). The config clears every source
# but the directory holding the hash-checked .nupkg. Its net8.0 build needs the
# runtime patch of DOTNET_SDK_8_VERSION or newer. The throwaway HOME has to
# exist: SDK 10, the default `dotnet` since spec 0009, refuses a missing one
# ("The user's home directory could not be determined"), which 8 and 9 didn't.
# Bump + get the hash with:
#   V=<ver>; curl -fsSL https://api.nuget.org/v3-flatcontainer/microsoft.sqlpackage/$V/microsoft.sqlpackage.$V.nupkg | sha512sum
ARG SQLPACKAGE_VERSION=170.6.60
ARG SQLPACKAGE_NUPKG_SHA512=9e5e39fbeb890a02dc42b588276eb9ce15d1d1182cea7364b0b0faa11caed3ce03fad40093c5d4d298298227844358e14434809d98c7837ab6033c0efb8d6f2b
RUN set -e; F=/tmp/sqlpackage-feed; mkdir -p "$F" /tmp/dotnet-home; \
    N="microsoft.sqlpackage.${SQLPACKAGE_VERSION}.nupkg"; \
    curl -fsSL "https://api.nuget.org/v3-flatcontainer/microsoft.sqlpackage/${SQLPACKAGE_VERSION}/${N}" -o "$F/$N"; \
    echo "${SQLPACKAGE_NUPKG_SHA512}  $F/$N" | sha512sum -c -; \
    printf '<?xml version="1.0" encoding="utf-8"?>\n<configuration><packageSources><clear /><add key="local" value="%s" /></packageSources></configuration>\n' "$F" \
      > "$F/nuget.config"; \
    HOME=/tmp/dotnet-home dotnet tool install microsoft.sqlpackage \
      --version "${SQLPACKAGE_VERSION}" --framework net8.0 \
      --tool-path /opt/sqlpackage --configfile "$F/nuget.config"; \
    rm -rf "$F" /tmp/dotnet-home; \
    ln -s /opt/sqlpackage/sqlpackage /usr/local/bin/sqlpackage; \
    sqlpackage /version

# Python Playwright in the system Python (pulled in by nodejs). It drives the
# bundled Chrome for Testing, so no Playwright browser is downloaded:
#   p.chromium.launch(executable_path=os.environ["CHROME_EXECUTABLE"])
# The build fails if its Chromium major differs from CHROME_FOR_TESTING_VERSION's.
COPY playwright-requirements.txt /tmp/playwright-requirements.txt
RUN set -e; \
    uv pip install --system --break-system-packages --no-cache \
      --require-hashes -r /tmp/playwright-requirements.txt; \
    rm /tmp/playwright-requirements.txt; \
    PW=$(python3 -c 'import json, pathlib, playwright; f = pathlib.Path(playwright.__file__).parent / "driver/package/browsers.json"; print(next(b["browserVersion"] for b in json.loads(f.read_text())["browsers"] if b["name"] == "chromium"))'); \
    [ "${PW%%.*}" = "${CHROME_FOR_TESTING_VERSION%%.*}" ] \
      || { echo "playwright targets Chromium $PW, bundled Chrome is ${CHROME_FOR_TESTING_VERSION}" >&2; exit 1; }

# Plain `tmux` mode swallows Shift+Enter so Claude's prompt sees only Enter,
# forcing users to type `\` for a literal newline. `always` is required
# (not `on`) because Claude does not send the kitty activation request that
# `on` waits for — see claude-code#26629. /etc/tmux.conf, not
# ~/.tmux.conf, because $HOME is masked by the claude-code-root named
# volume at runtime. Harmless under tmux -CC: iTerm2 control mode bypasses
# tmux's input layer. Placed after npm install so edits don't invalidate
# the heavy AWS CLI / uv / glab / npm download layers above.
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
# upstream layers (apt/npm/glab/aws/uv/tfenv).
COPY entrypoint.sh /usr/local/bin/claude-docker-entrypoint
RUN chmod +x /usr/local/bin/claude-docker-entrypoint \
 && git config --system include.path /tmp/claude-docker-gitconfig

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
