# ICU runtime for .NET globalization.
#
# Why ICU is its own concern: without libicu every single `dotnet` invocation
# dies at startup with a `System.Console.get_OutputEncoding` stack trace that
# names neither ICU nor globalization — the real line, `Couldn't find a valid
# ICU package installed on the system`, is buried. Cost ~35 MB; the alternative
# (DOTNET_SYSTEM_GLOBALIZATION_INVARIANT=1) silently changes culture-sensitive
# behaviour, so culture tests would pass here and fail in CI.
#
# Versioned package name tracks the base image (26.04/resolute ships libicu78);
# bump alongside the FROM digest — a wrong name fails the build loudly, which is
# the intent. `libicu-dev` would also work but drags in icu-devtools + libc6-dev
# for headers nothing uses. features/sql/stage.Dockerfile installs the same
# package; bump both.
ARG ICU_PACKAGE=libicu78
RUN --mount=type=cache,target=/var/cache/apt,sharing=locked \
    --mount=type=cache,target=/var/lib/apt,sharing=locked \
    rm -f /etc/apt/apt.conf.d/docker-clean \
 && echo 'Binary::apt::APT::Keep-Downloaded-Packages "true";' > /etc/apt/apt.conf.d/keep-cache \
 && apt-get update \
 && apt-get install -y --no-install-recommends "${ICU_PACKAGE}"

COPY --link --from=feat-dotnet /opt/dotnet /opt/dotnet
RUN ln -s /opt/dotnet/dotnet /usr/local/bin/dotnet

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
