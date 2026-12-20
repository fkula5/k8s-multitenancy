#!/usr/bin/env bash
# Wypisuje audit log API servera działającego klastra projektu (JSON, wpis na linię).
# Rozpoznaje wariant: k3d, Talos albo Multipass.
set -euo pipefail
cd "$(dirname "$0")/.."
# Bez konwersji ścieżek (np. /var/log w docker exec) w Git Bash / MSYS2 na Windows.
export MSYS_NO_PATHCONV=1

running() { [[ "$(docker inspect -f '{{.State.Running}}' "$1" 2>/dev/null)" == true ]]; }

if running k3d-k3s-multitenancy-server-0; then
  docker exec k3d-k3s-multitenancy-server-0 cat /var/log/k3s-audit.log
elif running talos-multitenancy-controlplane-1; then
  CP_IP=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' talos-multitenancy-controlplane-1)
  "$HOME/bin/talosctl-${TALOS_VERSION:-v1.11.6}" --talosconfig talosconfig -n "$CP_IP" \
    read /var/log/audit/kube/kube-apiserver.log
elif command -v multipass >/dev/null && multipass info k3s-server >/dev/null 2>&1; then
  multipass exec k3s-server -- sudo cat /var/log/k3s-audit.log
else
  echo "Nie znaleziono działającego klastra projektu (k3d, Talos, Multipass)" >&2
  exit 1
fi
