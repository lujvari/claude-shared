# 0024 — Narrow the deny-secret-reads hook

**Status:** done

## Purpose

`claude-docker/hooks/deny-secret-reads.py` refuses shell commands that would print a credential. On 2026-12-09 the host replayed every past denial from box and host transcripts against it (bus message 20261209T085559Z-998a8d): about 47 denials, about 7 real catches (all reads of secret files: `cat`/`grep -n` of `.env*` and `~/.bashrc`, plus one `env | sed` keeping part of the values) and about 40 false positives. Nearly all false positives came from the secret-named-variable branch: `echo`/`printf` of `$SECRET`, including `VAR=$(printf %s "$PAT" | base64 -w0)` prefixes and `printf … > file`. Each one costs a retry and pushes agents to `python3 -I` workarounds the hook cannot see. The owner's decision: narrow the hook to what it actually catches.

The named-variable branch goes as a whole, not only its `echo`/`printf` part. The hook tokenizes `$(…)` into its own pipeline, so it cannot tell `X=$(printenv PAT) cmd` from `printenv PAT`: the same false positive the replay found for `printf`. And with `echo $GH_TOKEN` allowed, a block on `printenv GH_TOKEN` is one retry away from being bypassed, so it would keep the cost without the protection.

## Requirements

- REQ-1: The hook SHALL allow commands that name a secret-named variable, in Bash (`echo`, `printf`, `print`, `printenv NAME`, `export -p NAME`, `declare -p NAME`) and in PowerShell (`$env:NAME` alone or in a string, `Write-Output`/`echo`/`Write-Host $env:NAME`, `gci env:NAME`, `[Environment]::GetEnvironmentVariable('NAME')`), including when they feed a variable assignment, an `export`, a file or a wrapper such as `docker exec`.
- REQ-2: The hook SHALL keep denying the whole-environment dumps it denied before 0024: bare `env` (also after `sudo`, or `env -0`), bare `printenv`, `export`/`export -p`, `declare -p`/`declare -x` without names, bare `set`, `Get-ChildItem env:`, `[Environment]::GetEnvironmentVariables()`, and these inside `bash -c`, `docker exec` and the other wrappers it already unwraps.
- REQ-3: The hook SHALL keep denying reads of secret files and stored git credentials exactly as before 0024, including `grep -o 'registry=https://[^ ]*' .npmrc`.
- REQ-4: The deny reason and the module docstring SHALL describe only what is still blocked: secret files, stored git credentials and whole-environment dumps.

## Scenarios

### Scenario: Lockfile regeneration with a base64 PAT (REQ-1)
- **Given** a box with `AZURE_DEVOPS_EXT_PAT` set
- **When** an agent runs `ADO_PAT_B64=$(printf %s "$AZURE_DEVOPS_EXT_PAT" | base64 -w0) npm install --package-lock-only --userconfig x`
- **Then** the hook allows it

### Scenario: Secret-named variable printed (REQ-1)
- **When** an agent runs `echo $GH_TOKEN`, `printenv GH_TOKEN` or PowerShell `$env:GH_TOKEN`
- **Then** the hook allows it (accepted risk: the owner chose cost over this guard)

### Scenario: Whole environment dumped (REQ-2)
- **When** an agent runs `env`, `sudo env`, `printenv`, `export -p`, `set`, `docker exec box env` or PowerShell `Get-ChildItem env:`
- **Then** the hook denies it, and `env | cut -d= -f1` is still allowed

### Scenario: Secret file read (REQ-3)
- **When** an agent runs `cat .env`, `grep -n X ~/.bashrc`, `git credential fill` or `grep -o 'registry=https://[^ ]*' .npmrc`
- **Then** the hook denies it, and `sed -E 's/(_authToken|_password)=.*/\1=<redacted>/' .npmrc` is allowed

### Scenario: Deny reason (REQ-4)
- **When** `env` is denied
- **Then** the reason says it would print the whole process environment and does not mention secret-named variables

## Out of scope

- Name-only redaction for `grep -o '^[A-Z_]*='` and `jq '… | keys'` (offered as optional). A plan critique found both leak: an anchored name-class pattern prints whole lines of value-only files (`api-key`, `id_rsa`, history) and of multi-line values, `keys` on a string prints its start in jq's error, and one redaction-shaped stage excuses every other stage of its pipeline. These shapes stay denied; `cut -d= -f1` and `sed -E 's/=.*/=<redacted>/'` remain the safe forms.
- Dumps the hook never caught and still does not: `printenv -0`, `env -u X`, bare `declare`/`typeset`, `[System.Environment]::GetEnvironmentVariables()`, `gci env: | Select Name, Value`, `env | cut -d= -f1 | xargs printenv`.
- The `permissions.deny` `Read(...)` rules for the Read tool.
