#!/usr/bin/env bash
# Stawia klaster k3s na maszynach wirtualnych Multipass:
#   k3s-server  - control plane
#   k3s-agent-1 - węzeł współdzielony
#   k3s-agent-2 - węzeł dedykowany dla team-b (taint + etykieta)
# Wynik: plik ./kubeconfig z dostępem administratora.
set -euo pipefail
cd "$(dirname "$0")/.."

SERVER=k3s-server
AGENTS=(k3s-agent-1 k3s-agent-2)
DEDICATED_NODE=k3s-agent-2
IMAGE=${IMAGE:-24.04}

launch() {
  if multipass info "$1" >/dev/null 2>&1; then
    echo "VM $1 już istnieje, pomijam"
  else
    multipass launch "$IMAGE" --name "$1" --cpus 2 --memory "$2" --disk 10G
  fi
}

echo "==> Maszyny wirtualne"
launch "$SERVER" 3G
for a in "${AGENTS[@]}"; do launch "$a" 2G; done

echo "==> Konfiguracja serwera (szyfrowanie sekretów, audit log)"
multipass transfer cluster/k3s-server-config.yaml "$SERVER":/tmp/config.yaml
multipass transfer cluster/audit-policy.yaml "$SERVER":/tmp/audit-policy.yaml
multipass exec "$SERVER" -- sudo mkdir -p /etc/rancher/k3s
multipass exec "$SERVER" -- sudo mv /tmp/config.yaml /etc/rancher/k3s/config.yaml
multipass exec "$SERVER" -- sudo mv /tmp/audit-policy.yaml /etc/rancher/k3s/audit-policy.yaml

echo "==> Instalacja k3s (serwer)"
multipass exec "$SERVER" -- bash -c 'curl -sfL https://get.k3s.io | sh -'

SERVER_IP=$(multipass info "$SERVER" | awk '/IPv4/ {print $2; exit}')
TOKEN=$(multipass exec "$SERVER" -- sudo cat /var/lib/rancher/k3s/server/node-token)

echo "==> Instalacja k3s (agenty)"
for a in "${AGENTS[@]}"; do
  multipass exec "$a" -- bash -c \
    "curl -sfL https://get.k3s.io | K3S_URL=https://${SERVER_IP}:6443 K3S_TOKEN=${TOKEN} sh -"
done

echo "==> kubeconfig administratora"
multipass exec "$SERVER" -- sudo cat /etc/rancher/k3s/k3s.yaml \
  | sed "s/127.0.0.1/${SERVER_IP}/" > kubeconfig
chmod 600 kubeconfig
export KUBECONFIG=$PWD/kubeconfig

kubectl wait --for=condition=Ready node --all --timeout=180s

echo "==> Węzeł dedykowany dla team-b"
kubectl label node "$DEDICATED_NODE" dedicated=team-b --overwrite
kubectl taint node "$DEDICATED_NODE" dedicated=team-b:NoSchedule --overwrite

kubectl get nodes -o wide
echo
echo "Gotowe. Ustaw: export KUBECONFIG=$PWD/kubeconfig"
