# Shared download stage: every feature's build stage starts FROM fetch, never
# from the base image, so a base rebuild (a Claude Code bump) reuses each
# feature's stage from the build cache without downloading it again.
# Same pinned Ubuntu as the Dockerfile's FROM; bump the two together.
FROM ubuntu:26.04@sha256:5e275723f82c67e387ba9e3c24baa0abdcb268917f276a0561c97bef9450d0b4 AS fetch

# pipefail propagates failures in RUN ... | ... — without this, a failed curl
# into tee/sha256sum silently succeeds and the build continues with bad data.
# Stages FROM fetch inherit it.
SHELL ["/bin/bash", "-eo", "pipefail", "-c"]

# What the stages download and unpack with: curl, unzip (AWS CLI, Gradle,
# Android cmdline-tools, Chrome for Testing), xz-utils (Flutter's .tar.xz),
# git (Flutter reads its version from its checkout; the aarch64 clone) and
# python3 (go-sqlcmd's .tar.bz2, unpacked with tarfile).
RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      ca-certificates curl unzip xz-utils git python3 \
 && rm -rf /var/lib/apt/lists/*
