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
# Nothing runs `dotnet` here, so this stage needs no ICU; the sql stage, which
# does, installs it.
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
    done
