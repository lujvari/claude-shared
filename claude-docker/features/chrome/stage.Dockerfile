# Chrome for Testing — headless browser for `flutter test --platform chrome`,
# web runs and Playwright. Ubuntu 26.04 ships no usable `chromium` (the archive
# package is a snap-transitional that needs snapd), and `google-chrome-stable`
# drags in systemd-sysv/wget/perl; the CfT tarball is a lean, pinnable,
# snap-free build. x86_64-only (Google publishes no arm64 CfT Linux build).
# Bump + get the sha:
#   V=<ver>; curl -fsSL https://storage.googleapis.com/chrome-for-testing-public/$V/linux64/chrome-linux64.zip | sha256sum
# Bump features/playwright/requirements.txt with it: Python Playwright drives
# this browser and must target the same Chromium major.
ARG CHROME_FOR_TESTING_VERSION=151.0.7922.77
ARG CHROME_FOR_TESTING_SHA256_X86_64=60a324a6e1d27b20f2035a2cdaf71641a739fe1f5571f63794773225820bce8a
# chromedriver — pinned to the SAME CfT release as the browser above, so the
# driver can never drift off Chrome's major version (the usual way a chromedriver
# setup rots). Required by `flutter drive` for web integration_test targets;
# without it a project's integration_test/ suite cannot run in this sandbox at
# all. Bump alongside CHROME_FOR_TESTING_VERSION + get the sha:
#   V=<ver>; curl -fsSL https://storage.googleapis.com/chrome-for-testing-public/$V/linux64/chromedriver-linux64.zip | sha256sum
ARG CHROMEDRIVER_SHA256_X86_64=65dca829d176845f864b794be1ecdd31e855f14ca9fa1eb93b2d1c0e7242abdd

# Pinned + sha256 verify; on other arches we skip it and `flutter build web`
# still works — only the browser-device test/run path is unavailable there.
# Installed under /opt so the claude-code-root named volume doesn't mask it.
# CHROME_EXECUTABLE (final.Dockerfile) points at a wrapper that forces
# --no-sandbox: Chrome's namespace sandbox needs user namespaces, which Docker's
# default seccomp profile denies under --cap-drop ALL, and its setuid-helper
# fallback is ruled out here (no setuid binaries, no-new-privileges). --no-sandbox
# is safe because the container itself is the security boundary.
# The matching chromedriver is installed in the same layer; final.Dockerfile
# links it and the wrapper onto PATH.
# /opt/chrome/VERSION holds the pinned version on every arch (the tree is
# otherwise empty off x86_64), so the playwright feature can check its
# Chromium major against it from another stage.
RUN set -e; ARCH=$(uname -m); \
    mkdir -p /opt/chrome; \
    printf '%s\n' "${CHROME_FOR_TESTING_VERSION}" > /opt/chrome/VERSION; \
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
   && rm /tmp/chromedriver.zip; \
    else \
      echo "Chrome for Testing unavailable for $ARCH; skipping (flutter build web still works)" >&2; \
    fi
