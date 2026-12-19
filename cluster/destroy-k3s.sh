#!/usr/bin/env bash
# Usuwa maszyny wirtualne klastra i lokalny kubeconfig.
set -euo pipefail
cd "$(dirname "$0")/.."
multipass delete --purge k3s-server k3s-agent-1 k3s-agent-2 || true
rm -f kubeconfig
