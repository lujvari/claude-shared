# SQL Server tools: go-sqlcmd (`sqlcmd`) to run queries and sqlpackage to
# publish dacpacs, so a box can verify database changes against a SQL Server it
# can reach. go-sqlcmd ships only .tar.bz2 and the fetch stage has no bzip2, so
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
    rm /tmp/sqlcmd.tar.bz2

# What `dotnet tool install` needs here: the SDK tree from the dotnet stage,
# DOTNET_ROOT so the sqlpackage launcher finds that runtime, and ICU (see
# features/dotnet/final.Dockerfile; same package, bump both). Stage-only:
# final.Dockerfile copies just /opt/sqlpackage, and the dotnet feature sets
# the image's DOTNET_ROOT.
ARG ICU_PACKAGE=libicu78
RUN apt-get update \
 && apt-get install -y --no-install-recommends "${ICU_PACKAGE}" \
 && rm -rf /var/lib/apt/lists/*
COPY --link --from=feat-dotnet /opt/dotnet /opt/dotnet
ENV DOTNET_ROOT=/opt/dotnet \
    DOTNET_CLI_TELEMETRY_OPTOUT=1 \
    DOTNET_NOLOGO=1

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
    HOME=/tmp/dotnet-home /opt/dotnet/dotnet tool install microsoft.sqlpackage \
      --version "${SQLPACKAGE_VERSION}" --framework net8.0 \
      --tool-path /opt/sqlpackage --configfile "$F/nuget.config"; \
    rm -rf "$F" /tmp/dotnet-home; \
    /opt/sqlpackage/sqlpackage /version
