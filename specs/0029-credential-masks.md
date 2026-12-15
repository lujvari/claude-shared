# 0029 — No stray credentials on the shared volume

**Status:** done

## Purpose

Every non-ephemeral box mounts the `claude-code-root` volume as its home, so any credential a tool writes there is readable from every box. Two such paths have no mask: `~/.config/ai-transcribe/api-key` (a key that no box uses) and `~/.azure`, where `az login` keeps its MSAL token cache. Only `~/.azure/azuredevops` is masked today (0001). The fix follows the `~/.aws` and `~/.config/glab-cli` precedent: a per-box tmpfs over the path.

`~/.azure` cannot simply be masked, because the `azure-devops` az extension that `az devops` needs is installed there (`~/.azure/cliextensions`), and profile boxes (`cd-apg`) use it. The extension moves into the azure feature image.

The OPEN item asked for an opt-in flag for each path. There is no new flag: `~/.azure` follows the existing `--ado` consent (the boxes that already see `az devops` state), and the transcribe key has no consumer in any box.

## Requirements

- REQ-1: In a non-ephemeral box, `~/.config/ai-transcribe` SHALL be an empty box-owned tmpfs, in every box.
- REQ-2: In a non-ephemeral box, `~/.azure` SHALL be an empty box-owned tmpfs unless the box is a default `--ado` box (`--ado` without a named ADO profile). This replaces the `~/.azure/azuredevops` mask; the `~/.azure-devops` mask stays as it is.
- REQ-3: The azure feature SHALL install the `azure-devops` az extension into the image, pinned by version and checked against the sha256 that the official extension index publishes, and SHALL set `AZURE_EXTENSION_DIR` to it, so `az devops` works in a box whose `~/.azure` is masked.
- REQ-4: A wheel that doesn't match its pinned hash SHALL fail the azure feature build.

## Scenarios

### Scenario: Transcribe key hidden (REQ-1)
- **Given** the volume holds `~/.config/ai-transcribe/api-key`
- **When** any box launches without `--ephemeral`
- **Then** `ls -A ~/.config/ai-transcribe` in the box prints nothing

### Scenario: az login stays in its box (REQ-2)
- **Given** a box launched without `--ado`, or with `--ado` under a named ADO profile
- **When** it runs `az login` and exits
- **Then** no new file appears under `~/.azure` on the volume, and a default `--ado` box still sees its own `~/.azure` state

### Scenario: az devops in a masked box (REQ-3)
- **Given** a profile box (`cd-apg`) with `~/.azure` masked
- **When** it runs `az devops -h`
- **Then** the command is found, from `AZURE_EXTENSION_DIR`, with no install prompt

### Scenario: Bad hash (REQ-4)
- **Given** `AZDEVOPS_EXT_SHA256` does not match the wheel
- **When** a box needing the azure feature launches
- **Then** the build fails in `feat-azure` and the box starts on its last good image, as for any failed recipe (0014)

## Out of scope

- Deleting the key or az state already on the volume: they are masked, and deleting is the owner's call.
- An opt-in flag for the transcribe key. Add one when a box needs it.
- `--ephemeral` boxes: they have no volume to leak from.
