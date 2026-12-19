#!/usr/bin/env bash
# Stawia klaster kind (Kubernetes w Dockerze) z Calico jako CNI.
#   multitenancy-control-plane
#   multitenancy-worker   - węzeł współdzielony
#   multitenancy-worker2  - węzeł dedykowany dla team-b (etykieta + taint)
# Wynik: plik ./kubeconfig z dostępem administratora.
set -euo pipefail
cd "$(dirname "$0")/.."

NAME=${CLUSTER_NAME:-multitenancy}
CALICO_VERSION=${CALICO_VERSION:-v3.29.3}
DEDICATED_NODE=$NAME-worker2

if kind get clusters 2>/dev/null | grep -qx "$NAME"; then
  echo "Klaster $NAME już istnieje, pomijam tworzenie"
else
  kind create cluster --name "$NAME" --config cluster/kind-config.yaml \
    --kubeconfig kubeconfig
fi
kind get kubeconfig --name "$NAME" > kubeconfig
chmod 600 kubeconfig
export KUBECONFIG=$PWD/kubeconfig

echo "==> Calico $CALICO_VERSION (CNI egzekwujący NetworkPolicy)"
kubectl apply -f "https://raw.githubusercontent.com/projectcalico/calico/${CALICO_VERSION}/manifests/calico.yaml"
kubectl -n kube-system rollout status daemonset/calico-node --timeout=300s
kubectl wait --for=condition=Ready node --all --timeout=300s

echo "==> Węzeł dedykowany dla team-b"
kubectl label node "$DEDICATED_NODE" dedicated=team-b --overwrite
kubectl taint node "$DEDICATED_NODE" dedicated=team-b:NoSchedule --overwrite

kubectl get nodes -o wide
echo
echo "Gotowe. Ustaw: export KUBECONFIG=$PWD/kubeconfig"
