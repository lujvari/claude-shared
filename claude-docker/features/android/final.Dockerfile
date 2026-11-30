# The JDK the stage ran sdkmanager on, for Gradle and sdkmanager at runtime.
RUN --mount=type=cache,target=/var/cache/apt,sharing=locked \
    --mount=type=cache,target=/var/lib/apt,sharing=locked \
    rm -f /etc/apt/apt.conf.d/docker-clean \
 && echo 'Binary::apt::APT::Keep-Downloaded-Packages "true";' > /etc/apt/apt.conf.d/keep-cache \
 && apt-get update \
 && apt-get install -y --no-install-recommends openjdk-17-jdk-headless

# Same value as stage.Dockerfile's GRADLE_VERSION; a mismatch fails the COPY.
ARG GRADLE_VERSION=8.10
COPY --link --from=feat-android /opt/gradle-${GRADLE_VERSION} /opt/gradle-${GRADLE_VERSION}
COPY --link --chown=1000:1000 --from=feat-android /opt/android-sdk /opt/android-sdk
ENV ANDROID_HOME=/opt/android-sdk \
    ANDROID_SDK_ROOT=/opt/android-sdk
ENV PATH=${ANDROID_HOME}/cmdline-tools/latest/bin:${ANDROID_HOME}/platform-tools:/opt/gradle-${GRADLE_VERSION}/bin:${PATH}
