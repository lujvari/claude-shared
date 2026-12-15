# Plan 0029 — No stray credentials on the shared volume

**Spec:** specs/0029-credential-masks.md

**Status:** done

## Steps

1. New `claude-docker/features/azure/stage.Dockerfile`: download `azure_devops-${AZDEVOPS_EXT_VERSION}-py2.py3-none-any.whl` from the release URL in the extension index into `/opt/az-whl/` and `sha256sum -c` it against `AZDEVOPS_EXT_SHA256` (REQ-4). The wheel is pure Python, so there is no per-arch hash. Pin 1.0.11 (min az core 2.30.0); 1.0.12 needs core 2.92.0, and the apt `azure-cli` is unpinned.
2. `claude-docker/features/azure/final.Dockerfile`: after the apt install, `RUN --mount=type=bind,from=feat-azure,…` runs `az extension add --source <whl> --yes` with `AZURE_EXTENSION_DIR=/opt/az-extensions` and a throwaway `AZURE_CONFIG_DIR` (HOME is `/nonexistent`), then `ENV AZURE_EXTENSION_DIR=/opt/az-extensions` (REQ-3).
3. `claude-docker/run.sh` mask block: the `~/.azure/azuredevops` tmpfs becomes `~/.azure`, under the same condition; an unconditional `~/.config/ai-transcribe` tmpfs is added (REQ-1, REQ-2).
4. `claude-docker/Dockerfile`: pre-create `~/.config/ai-transcribe` owned by uid 1000, beside the other mount points.
5. Docs: README rows for `--ado` and the mask list, `specs/CURRENT.md` lines 56 and 82, drop the OPEN.md item.

Proof: `bash -n`; `lib/test_features.py` and the rest of the unit tests; `features_dockerfile` renders the azure stage and final snippets in order. Docker builds can't run in the box.

## Acceptance

- [x] Unit tests pass, and the rendered Dockerfile for `azure` holds `FROM fetch AS feat-azure` before `final-azure`
- [x] REQ-1, REQ-2: the mask holds in a non-ado box (owner ran `ls -A ~/.config/ai-transcribe ~/.azure` in the relaunched claude-shared box: both empty)
- [ ] REQ-2: a default `--ado` box (cd-ct) still sees the volume's `~/.azure`; asked of the host on the bus (`20261215T112611Z-3cb7c4`)
- [x] Wheel hash checked against the downloaded 1.0.11 wheel
- [ ] REQ-3 `az devops -h` in cd-apg — waived: owner policy, fix on first failure in use
