# OpenJDK 17 (headless) — Android Gradle Plugin 8.x requires JDK 17. Headless
# is sufficient: no AWT/Swing in a CLI build. Same apt trust model as the
# Ubuntu base; no third-party repo. Installed here only so sdkmanager can run;
# final.Dockerfile installs the same package in the image.
RUN apt-get update \
 && apt-get install -y --no-install-recommends openjdk-17-jdk-headless \
 && rm -rf /var/lib/apt/lists/*

# Gradle 8.10 — pinned. Projects pin their own version via
# gradle-wrapper.properties (the wrapper downloads on first run); the system
# gradle is for bootstrapping new projects (`gradle wrapper --gradle-version
# X.Y`) and for environments where wrapper download is blocked. Installed
# under /opt to survive the claude-code-root named volume (same rationale as
# tfenv/tofuenv). Stays root-owned: gradle never writes to its own
# install tree (its caches live in ~/.gradle). Hash matches
# services.gradle.org/distributions/gradle-${GRADLE_VERSION}-bin.zip.sha256.
# final.Dockerfile repeats GRADLE_VERSION for the directory name; bump both.
ARG GRADLE_VERSION=8.10
ARG GRADLE_SHA256=5b9c5eb3f9fc2c94abaea57d90bd78747ca117ddbbf96c859d3741181a12bf2a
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
# components into ANDROID_HOME on demand; final.Dockerfile sets that with
# COPY --chown.
#
# Platform + Build-Tools versions track Android API level; bump them in
# step. Three SDK packages cost ~500 MB image-side; that's the price of
# building Android locally without an Android Studio install. Gradle
# dependency cache (~/.gradle) is per-project and lives in the
# claude-code-root named volume, so it persists across container runs.
#
# Licenses are accepted via `printf 'y\n%.0s' $(seq 1 50)`, NOT `yes |`:
# under the `SHELL [..., -eo, pipefail]` inherited from fetch, `yes` getting
# SIGPIPE when sdkmanager closes stdin yields exit 141 and fails the
# RUN. printf streams a fixed number of acks and exits clean. 50 covers
# the current ~6 EULAs with headroom; bump if a future SDK adds more.
ARG ANDROID_CMDLINE_TOOLS_VERSION=11076708
ARG ANDROID_CMDLINE_TOOLS_SHA256=2d2d50857e4eb553af5a6dc3ad507a17adf43d115264b1afc116f95c92e5e258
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
      "build-tools;34.0.0" > /dev/null
