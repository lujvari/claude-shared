# Go toolchain at /usr/local/go: Go projects' pre-commit hooks run go vet /
# staticcheck / go test from Claude's Bash tool. Bump + get the hashes with:
#   curl -fsSL 'https://go.dev/dl/?mode=json' | jq -r '.[0] | .version, (.files[]|select(.os=="linux" and .kind=="archive" and (.arch=="amd64" or .arch=="arm64"))|"\(.arch) \(.sha256)")'
ARG GO_VERSION=1.27.3
ARG GO_SHA256_X86_64=65efbc80fdc1fa2cd2631cad5b481777a68e8725f34e89f50fc6ac714e379b40
ARG GO_SHA256_AARCH64=a06e99309dbcbdca1a8ccd2282c3ee146e55930886e26b4f1193269587165f49
RUN set -e; ARCH=$(uname -m); \
    case "$ARCH" in \
      x86_64)  GOARCH=amd64; SHA="${GO_SHA256_X86_64}" ;; \
      aarch64) GOARCH=arm64; SHA="${GO_SHA256_AARCH64}" ;; \
      *) echo "Unsupported arch for Go: $ARCH" >&2; exit 1 ;; \
    esac; \
    curl -fsSL "https://go.dev/dl/go${GO_VERSION}.linux-${GOARCH}.tar.gz" -o /tmp/go.tar.gz; \
    echo "${SHA}  /tmp/go.tar.gz" | sha256sum -c -; \
    tar -xzf /tmp/go.tar.gz -C /usr/local --no-same-owner; \
    rm /tmp/go.tar.gz
