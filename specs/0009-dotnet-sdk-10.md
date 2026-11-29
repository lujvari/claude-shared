# 0009 — .NET SDK 10 in the box image

**Status:** approved

## Purpose

SBP.DataChecks moved to `net10.0` (commit `ba476db`), and the box image ships only SDK 8 and 9, so a box cannot build or test it. An SDK can only build target frameworks it knows. SDK 10 joins 8 and 9 side by side; it does not replace them, because the other SBP.* repos still target `net8.0` and `net9.0`. The sbp.ct box is the first user.

## Requirements

- REQ-1: Every box SHALL offer the .NET SDK 10 next to SDKs 8 and 9, on both amd64 and arm64.
- REQ-2: A box SHALL build and test a `net10.0` project, ASP.NET Core included, with no download of an SDK or runtime at run time.
- REQ-3: The SDK 10 tarball SHALL be pinned to one version and checked against a sha512 kept in version control, as SDKs 8 and 9 are.

## Scenarios

### Scenario: List SDKs
- **Given** a box from the rebuilt image
- **When** it runs `dotnet --list-sdks`
- **Then** one 8.0, one 9.0 and one 10.0 SDK are listed

### Scenario: Build a net10.0 web project
- **Given** a box from the rebuilt image
- **When** it builds and tests a `net10.0` solution that references ASP.NET Core
- **Then** both succeed

### Scenario: Tampered tarball
- **Given** an SDK 10 download whose sha512 doesn't match the pinned one
- **When** the image builds
- **Then** the build fails

## Constraints

- Pinned version: 10.0.404 (the latest SDK of .NET 10.0.15, released 2026-11-10).

## Decisions

- With no `global.json`, `dotnet` picks the newest SDK. SDK 10 therefore becomes the default for repos that target 8 or 9. It builds those targets, and the runtimes for 8 and 9 stay in the image for `dotnet test`. If a repo needs an older SDK's behaviour, it pins that SDK in its own `global.json`, not here.

## Out of scope

- Removing SDK 8 or 9.
- The ct stage definition, the `--cwd` launcher option, and the relaunch line for sbp.ct. Those are separate items from the same request.
