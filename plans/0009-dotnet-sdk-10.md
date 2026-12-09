# Plan 0009 — .NET SDK 10 in the box image

**Spec:** specs/0009-dotnet-sdk-10.md
**Effort:** simple
**Status:** done

## Changes

- `claude-docker/Dockerfile` — `DOTNET_SDK_10_*` ARGs (version + x86_64 and aarch64 sha512) next to 8 and 9; a `SHA10` arm in the arch `case`; a third entry in the `for spec` loop; the comments that say "8 + 9" now say 8, 9 and 10, with the reason SBP.DataChecks needs 10 and the default-SDK note.
- `claude-docker/Dockerfile` sqlpackage step: create its throwaway `HOME` (`/tmp/dotnet-home`) before `dotnet tool install`. SDK 10, now the default `dotnet`, refuses a HOME that doesn't exist, and the first host rebuild failed there.
- `claude-docker/README.md:493` — "SDKs 8 and 9" becomes 8, 9 and 10.
- `specs/CURRENT.md` — one line: the image ships SDKs 8, 9 and 10 side by side.

## Acceptance Checklist

- [x] REQ-3: download both 10.0.404 tarballs from the URL the Dockerfile builds and run the Dockerfile's `sha512sum -c` on them against the pinned ARGs; flip one hex digit and it fails. — verified: x64 and arm64 OK; tampered hash rc=1.
- [x] REQ-1, REQ-2: (here) copy `/opt/dotnet` to the scratchpad, extract the x64 tarball into it with the Dockerfile's `tar` flags, then `dotnet --list-sdks` shows 8.0.428, 9.0.318 and 10.0.404; `dotnet new web` + `dotnet new xunit` on `net10.0` build and test. — verified: SDKs 8.0.428, 9.0.318, 10.0.404; AspNetCore.App 8.0.34, 9.0.20, 10.0.15; `dotnet test` 1/1 passed on net10.0.
- [x] sqlpackage step under SDK 10: with 8, 9 and 10 side by side, the step's `dotnet tool install` and a HOME that doesn't exist fail with the host's error; with the HOME created, it installs, and `sqlpackage /version` prints 170.6.60.2. — verified: here.
- [x] REQ-1, REQ-2: (live) after the host rebuilds the image, sbp.ct runs `dotnet --list-sdks` and builds and tests `Source/Backend/SBP.DataChecks.Api.sln`. Open until sbp.ct reports back. — waived: owner policy 2026-12-09, no hand-run live checks; fix on first failure in use.
