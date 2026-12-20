#!/usr/bin/env bash
# Usuwa klaster k3d projektu i lokalny kubeconfig.
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="$HOME/bin:$PATH"
k3d cluster delete k3s-multitenancy
rm -f kubeconfig
