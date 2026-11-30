# Flutter — pinned stable. The official versioned tarball is x86_64-ONLY (Flutter
# ships no arm64 Linux archive), so the sha pins only that arch; aarch64 falls
# back to a git clone at the same tag. Bump with:
#   curl -fsSL https://storage.googleapis.com/flutter_infra_release/releases/releases_linux.json \
#     | jq -r '.releases[] | select(.version=="'"$FLUTTER_VERSION"'" and .channel=="stable") | .sha256'
# 3.44.9 ships Dart 3.12.2 (RingRecipe's supabase_flutter ^2.5 floors Dart 3.3).
ARG FLUTTER_VERSION=3.44.9
ARG FLUTTER_SHA256_X86_64=a9120fa4a01048bdef438ddc3a2d4b7389662ea98a95db86eeaf10382bc4efcb

# Flutter SDK (web-first). x86_64 uses the pinned, checksum-verified stable
# tarball (.tar.xz — hence the xz-utils in the fetch stage); aarch64 falls
# back to a shallow git clone at the same tag, since Flutter publishes no arm64
# Linux tarball. Installed under /opt so the claude-code-root named volume
# doesn't mask it at runtime (same rationale as tfenv/gradle/android-sdk).
# Owned by the runtime user (uid 1000): the flutter tool takes a lock on, and
# refreshes stamps in, bin/cache inside the SDK on every run. final.Dockerfile
# sets that with COPY --chown.
# safe.directory is set --system (persists in /etc/gitconfig; a ~/.gitconfig
# entry would be masked by the volume) so Flutter's internal git calls — it reads
# its own version from the SDK's git checkout, so .git must stay — never trip
# dubious-ownership. Set here before flutter runs, and again in final.Dockerfile
# for the image. We enable web (default-on in 3.x, so it survives the masked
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
           /opt/flutter/bin/cache/artifacts/engine/ios*
