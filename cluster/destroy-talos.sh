#!/usr/bin/env bash
# Usuwa klaster Talos projektu oraz lokalne kubeconfig i talosconfig.
set -euo pipefail
cd "$(dirname "$0")/.."
TALOSCTL=$HOME/bin/talosctl-${TALOS_VERSION:-v1.11.6}
[[ -x $TALOSCTL ]] && "$TALOSCTL" cluster destroy --provisioner docker --name talos-multitenancy || true
rm -f kubeconfig talosconfig
