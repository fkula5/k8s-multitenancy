#!/usr/bin/env bash
# Usuwa klaster kind projektu i lokalny kubeconfig.
set -euo pipefail
cd "$(dirname "$0")/.."
kind delete cluster --name "${CLUSTER_NAME:-multitenancy}"
rm -f kubeconfig
