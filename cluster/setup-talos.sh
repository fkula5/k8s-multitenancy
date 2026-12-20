#!/usr/bin/env bash
# Stawia klaster Talos Linux w Dockerze (talosctl, provisioner docker):
#   talos-multitenancy-controlplane-1 - control plane
#   talos-multitenancy-worker-1       - węzeł współdzielony
#   talos-multitenancy-worker-2       - węzeł dedykowany dla team-b (etykieta + taint)
# Węzły nie mają SSH ani powłoki; zarządzanie wyłącznie przez API (talosctl).
# Szyfrowanie Secrets jest w Talosie włączone domyślnie, polityka audytu
# z cluster/audit-policy.yaml trafia do konfiguracji maszyn.
# Wynik: ./kubeconfig (administrator klastra) i ./talosconfig (administrator węzłów).
set -euo pipefail
cd "$(dirname "$0")/.."

# v1.12+ nie startuje na jądrze WSL2 6.6 (sprawdzone: v1.14, błąd montowania
# /etc przez overlayfs). v1.11.6 działa.
TALOS_VERSION=${TALOS_VERSION:-v1.11.6}
CALICO_VERSION=${CALICO_VERSION:-v3.29.3}
NAME=talos-multitenancy
CP=$NAME-controlplane-1
DEDICATED_NODE=$NAME-worker-2
TALOSCTL=$HOME/bin/talosctl-$TALOS_VERSION

if [[ ! -x $TALOSCTL ]]; then
  echo "==> talosctl $TALOS_VERSION -> $TALOSCTL"
  mkdir -p "$HOME/bin"
  curl -fsSL -o "$TALOSCTL" \
    "https://github.com/siderolabs/talos/releases/download/$TALOS_VERSION/talosctl-linux-amd64"
  chmod +x "$TALOSCTL"
fi

# Polityka audytu jako łatka konfiguracji maszyn (ten sam plik co dla k3s).
AUDIT_PATCH=$(mktemp)
trap 'rm -f "$AUDIT_PATCH"' EXIT
{ printf 'cluster:\n  apiServer:\n    auditPolicy:\n'; sed 's/^/      /' cluster/audit-policy.yaml; } > "$AUDIT_PATCH"

if docker inspect "$CP" >/dev/null 2>&1; then
  echo "Klaster $NAME już istnieje, pomijam tworzenie"
else
  echo "==> Klaster Talos $TALOS_VERSION"
  # Bez CNI węzły nie będą Ready, dopóki nie wejdzie Calico, stąd pominięcie
  # tego sprawdzenia. Bez wpisywania się do ~/.kube/config.
  "$TALOSCTL" cluster create --provisioner docker --name "$NAME" \
    --workers 2 --memory 2048 --memory-workers 1536 \
    --config-patch @cluster/talos/cni-none.yaml \
    --config-patch "@$AUDIT_PATCH" \
    --talosconfig "$PWD/talosconfig" \
    --skip-kubeconfig --skip-k8s-node-readiness-check
fi
chmod 600 talosconfig

echo "==> kubeconfig administratora"
CP_IP=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' "$CP")
"$TALOSCTL" --talosconfig talosconfig -n "$CP_IP" kubeconfig kubeconfig --force
# Przy Docker Desktop (WSL2, macOS) sieć klastra nie jest osiągalna z hosta;
# API jest wystawione na porcie 127.0.0.1, który działa w obu przypadkach.
API_PORT=$(docker port "$CP" 6443/tcp | head -n1 | sed 's/.*://')
sed -i "s#server: https://.*#server: https://127.0.0.1:${API_PORT}#" kubeconfig
chmod 600 kubeconfig
export KUBECONFIG=$PWD/kubeconfig

for _ in $(seq 1 60); do kubectl get nodes >/dev/null 2>&1 && break; sleep 5; done

echo "==> Calico $CALICO_VERSION (CNI egzekwujący NetworkPolicy)"
kubectl apply -f "https://raw.githubusercontent.com/projectcalico/calico/${CALICO_VERSION}/manifests/calico.yaml" >/dev/null
kubectl -n kube-system rollout status daemonset/calico-node --timeout=600s
kubectl wait --for=condition=Ready node --all --timeout=300s

echo "==> Węzeł dedykowany dla team-b"
kubectl label node "$DEDICATED_NODE" dedicated=team-b --overwrite
kubectl taint node "$DEDICATED_NODE" dedicated=team-b:NoSchedule --overwrite

kubectl get nodes -o wide
echo
echo "Gotowe. Ustaw: export KUBECONFIG=$PWD/kubeconfig"
