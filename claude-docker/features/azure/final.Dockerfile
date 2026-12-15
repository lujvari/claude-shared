# Azure CLI — Microsoft's apt repo. Same trust model as the base's `gh` block:
# keyring fetched at build, repo pinned by signed-by. No version pin (matches
# `gh`); MS publishes only the latest in this repo, so rebuilds track upstream.
# Suite is pinned to `noble` (Ubuntu 24.04 LTS) because MS does not yet ship a
# suite for `resolute` (26.04 dev branch); the noble package is glibc-compatible
# on 26.04 and is what MS's `aka.ms/InstallAzureCLIDeb` installer falls back to
# for unsupported releases. Bump the AZ_DIST suite when MS adds a 26.04 suite.
# Why a feature (not `uv tool install azure-cli`): PyPI's azure-cli is frozen at
# 2.0.67 (2018); MS only ships current `az` via apt/yum/MSI. `--ado` controls
# credential forwarding (AZURE_DEVOPS_EXT_PAT) and brings this feature.
# A final-stage step only (apt into the system): the apt cache mounts let a base
# rebuild reinstall from cache; docker-clean would empty them after each install.
# gpg gets a throwaway GNUPGHOME: HOME is /nonexistent in the final stages, and
# gpg refuses to run when it cannot create its home directory.
ARG AZ_DIST=noble
RUN --mount=type=cache,target=/var/cache/apt,sharing=locked \
    --mount=type=cache,target=/var/lib/apt,sharing=locked \
    rm -f /etc/apt/apt.conf.d/docker-clean \
 && echo 'Binary::apt::APT::Keep-Downloaded-Packages "true";' > /etc/apt/apt.conf.d/keep-cache \
 && install -d -m 0755 /etc/apt/keyrings \
 && export GNUPGHOME=$(mktemp -d) \
 && curl -fsSL https://packages.microsoft.com/keys/microsoft.asc \
      | gpg --dearmor -o /etc/apt/keyrings/microsoft.gpg \
 && rm -rf "$GNUPGHOME" && unset GNUPGHOME \
 && chmod go+r /etc/apt/keyrings/microsoft.gpg \
 && echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/microsoft.gpg] https://packages.microsoft.com/repos/azure-cli/ ${AZ_DIST} main" \
      > /etc/apt/sources.list.d/azure-cli.list \
 && apt-get update \
 && apt-get install -y --no-install-recommends azure-cli

# azure-devops extension (spec 0029) from the hash-checked wheel in feat-azure,
# into the image rather than ~/.azure/cliextensions on the volume: ~/.azure is
# masked in every box but a default --ado one. pip fetches the extension's
# dependencies at build time, as `az extension add` did on the volume. A
# throwaway AZURE_CONFIG_DIR because HOME is /nonexistent here. The directory
# is root-owned, so `az extension add` inside a box fails; bump it here.
RUN --mount=type=bind,from=feat-azure,source=/opt/az-whl,target=/tmp/az-whl \
    set -e; cfg=$(mktemp -d); \
    AZURE_CONFIG_DIR="$cfg" AZURE_EXTENSION_DIR=/opt/az-extensions \
      az extension add --source /tmp/az-whl/azure_devops-*.whl --yes --only-show-errors; \
    rm -rf "$cfg"; \
    test -d /opt/az-extensions/azure-devops
ENV AZURE_EXTENSION_DIR=/opt/az-extensions
