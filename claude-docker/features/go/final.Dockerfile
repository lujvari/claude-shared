COPY --link --from=feat-go /usr/local/go /usr/local/go

# On PATH through ENV, not ~/.bashrc: Claude's Bash tool doesn't take PATH from
# the rc file, so a .bashrc-only Go was invisible to agent commits and their
# pre-commit hooks. GOPATH sits in the claude-code-root volume, so `go install`ed
# tools (staticcheck) persist and stay on PATH. No GOROOT: `go` derives it, and
# a stale GOROOT left in a volume's .bashrc would point it at the wrong tree.
ENV GOPATH=/home/claude/go \
    PATH=/usr/local/go/bin:/home/claude/go/bin:${PATH}
