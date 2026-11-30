# tfenv — pure-bash terraform version manager. Arch-independent (just
# bash scripts), so a single sha256 covers amd64 and arm64. We deliberately
# ship NO terraform binary; the project's `.terraform-version` (or an
# interactive `tfenv install <v>`) fetches the right version from
# releases.hashicorp.com at runtime, in the same runtime-fetch class as
# `pnpm dlx`/`uvx`. Installed under /opt (not $HOME) so image-level
# version bumps aren't shadowed by the claude-code-root named volume.
# Owned by the runtime user (uid 1000): `tfenv install` writes versions/
# inside the tfenv tree. final.Dockerfile sets that with COPY --chown.
ARG TFENV_VERSION=3.0.0
ARG TFENV_SHA256=463132e45a211fa3faf85e62fdfaa9bb746343ff1954ccbad91cae743df3b648
RUN curl -fsSL "https://github.com/tfutils/tfenv/archive/refs/tags/v${TFENV_VERSION}.tar.gz" \
      -o /tmp/tfenv.tar.gz \
 && echo "${TFENV_SHA256}  /tmp/tfenv.tar.gz" | sha256sum -c - \
 && mkdir -p /opt/tfenv \
 && tar -xzf /tmp/tfenv.tar.gz -C /opt/tfenv --strip-components=1 \
 && rm /tmp/tfenv.tar.gz

# tofuenv — OpenTofu version manager. Same rationale as tfenv above:
# pure-bash, arch-independent, ship NO tofu binary version (projects pin
# their own via .opentofu-version). Installed under /opt for the same
# upgrade-cleanliness reason — anything under $HOME would be frozen by the
# claude-code-root named volume on first run. Owned by uid 1000 like tfenv.
ARG TOFUENV_VERSION=1.0.7
ARG TOFUENV_SHA256=047c6a01a0d4c7ded2cf126ae1e891bb3479b2544ec2d2f0d3951de2d08f6c7d
RUN curl -fsSL "https://github.com/tofuutils/tofuenv/archive/refs/tags/v${TOFUENV_VERSION}.tar.gz" \
      -o /tmp/tofuenv.tar.gz \
 && echo "${TOFUENV_SHA256}  /tmp/tofuenv.tar.gz" | sha256sum -c - \
 && mkdir -p /opt/tofuenv \
 && tar -xzf /tmp/tofuenv.tar.gz -C /opt/tofuenv --strip-components=1 \
 && rm /tmp/tofuenv.tar.gz
