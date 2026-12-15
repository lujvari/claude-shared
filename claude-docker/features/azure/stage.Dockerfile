# azure-devops az extension wheel (spec 0029): baked into the image so `az
# devops` works in a box whose ~/.azure is masked. Pure Python: one wheel, no
# per-arch hash. Pinned to 1.0.11 (min az core 2.30.0) because the apt
# azure-cli is unpinned; 1.0.12 needs core 2.92.0. Bump + get the hash with:
#   curl -fsSL https://raw.githubusercontent.com/Azure/azure-cli-extensions/main/src/index.json \
#     | jq -r '.extensions["azure-devops"][-1] | .metadata.version, .downloadUrl, .sha256Digest, .metadata["azext.minCliCoreVersion"]'
ARG AZDEVOPS_EXT_VERSION=1.0.11
ARG AZDEVOPS_EXT_RELEASE=20261109.1
ARG AZDEVOPS_EXT_SHA256=9610253a7027af4b6d3fbceaceddcaa0a97ae5ab90294399312a0ec97503715b
RUN set -e; \
    whl="azure_devops-${AZDEVOPS_EXT_VERSION}-py2.py3-none-any.whl"; \
    mkdir -p /opt/az-whl; \
    curl -fsSL "https://github.com/Azure/azure-devops-cli-extension/releases/download/${AZDEVOPS_EXT_RELEASE}/${whl}" \
      -o "/opt/az-whl/${whl}"; \
    echo "${AZDEVOPS_EXT_SHA256}  /opt/az-whl/${whl}" | sha256sum -c -
