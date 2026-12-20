#!/usr/bin/env bash
# Domyślny wariant (`make cluster`): k3s w Dockerze (k3d) zamiast Multipass.
# Te same ustawienia co w k3s-server-config.yaml: szyfrowanie Secrets, audit log.
# Jeśli k3d nie jest zainstalowany, skrypt pobiera go do ~/bin.
#   k3d-k3s-multitenancy-server-0 - control plane
#   ...-agent-0                   - węzeł współdzielony
#   ...-agent-1                   - węzeł dedykowany dla team-b (taint + etykieta)
# Wynik: plik ./kubeconfig z dostępem administratora. Bez mapowania portów.
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="$HOME/bin:$PATH"

NAME=k3s-multitenancy
DEDICATED_NODE=k3d-$NAME-agent-1
K3D_VERSION=${K3D_VERSION:-v5.9.0}

if ! command -v k3d >/dev/null; then
  echo "==> k3d $K3D_VERSION -> ~/bin"
  mkdir -p "$HOME/bin"
  curl -fsSL https://raw.githubusercontent.com/k3d-io/k3d/main/install.sh \
    | TAG="$K3D_VERSION" USE_SUDO=false K3D_INSTALL_DIR="$HOME/bin" bash
fi

if k3d cluster list "$NAME" >/dev/null 2>&1; then
  echo "Klaster $NAME już istnieje, pomijam tworzenie"
  k3d cluster start "$NAME" --wait
else
  k3d cluster create "$NAME" \
    --servers 1 --agents 2 --no-lb --wait \
    --volume "$PWD/cluster/audit-policy.yaml:/etc/rancher/k3s/audit-policy.yaml@server:0" \
    --k3s-arg "--secrets-encryption@server:0" \
    --k3s-arg "--kube-apiserver-arg=audit-policy-file=/etc/rancher/k3s/audit-policy.yaml@server:0" \
    --k3s-arg "--kube-apiserver-arg=audit-log-path=/var/log/k3s-audit.log@server:0" \
    --k3s-arg "--kube-apiserver-arg=audit-log-maxage=7@server:0" \
    --k3s-arg "--kube-apiserver-arg=audit-log-maxbackup=3@server:0" \
    --k3s-arg "--kube-apiserver-arg=audit-log-maxsize=50@server:0"
fi

k3d kubeconfig get "$NAME" > kubeconfig
chmod 600 kubeconfig
export KUBECONFIG=$PWD/kubeconfig

kubectl wait --for=condition=Ready node --all --timeout=180s

echo "==> Węzeł dedykowany dla team-b"
kubectl label node "$DEDICATED_NODE" dedicated=team-b --overwrite
kubectl taint node "$DEDICATED_NODE" dedicated=team-b:NoSchedule --overwrite

kubectl get nodes -o wide
echo
echo "Gotowe. Ustaw: export KUBECONFIG=$PWD/kubeconfig"
