#!/usr/bin/env bash
# Tworzy użytkownika z certyfikatem klienta podpisanym przez CA klastra
# (CertificateSigningRequest API) i osobny kubeconfig dla niego.
#
# Użycie: users/create-user.sh <użytkownik> <grupa> [namespace]
#   users/create-user.sh anna team-a-devs team-a
#   users/create-user.sh magdalena platform-admins
#
# Grupa trafia do pola O certyfikatu i to na niej opiera się RBAC.
set -euo pipefail
cd "$(dirname "$0")"

NAME=${1:?podaj nazwę użytkownika}
GROUP=${2:?podaj grupę}
NS=${3:-default}

openssl genrsa -out "$NAME.key" 2048 2>/dev/null
openssl req -new -key "$NAME.key" -out "$NAME.csr" -subj "/CN=$NAME/O=$GROUP"

kubectl delete csr "$NAME" --ignore-not-found >/dev/null
kubectl apply -f - <<EOF
apiVersion: certificates.k8s.io/v1
kind: CertificateSigningRequest
metadata:
  name: $NAME
spec:
  request: $(base64 < "$NAME.csr" | tr -d '\n')
  signerName: kubernetes.io/kube-apiserver-client
  expirationSeconds: 604800
  usages: ["client auth"]
EOF
kubectl certificate approve "$NAME"

for _ in $(seq 1 10); do
  CERT=$(kubectl get csr "$NAME" -o jsonpath='{.status.certificate}')
  [[ -n "$CERT" ]] && break
  sleep 1
done
echo "$CERT" | base64 -d > "$NAME.crt"

SERVER=$(kubectl config view --minify -o jsonpath='{.clusters[0].cluster.server}')
CA=$(kubectl config view --raw --minify -o jsonpath='{.clusters[0].cluster.certificate-authority-data}')
KC="$NAME.kubeconfig"
rm -f "$KC"
kubectl config --kubeconfig="$KC" set-cluster k3s --server="$SERVER" >/dev/null
kubectl config --kubeconfig="$KC" set clusters.k3s.certificate-authority-data "$CA" >/dev/null
kubectl config --kubeconfig="$KC" set-credentials "$NAME" \
  --client-certificate="$NAME.crt" --client-key="$NAME.key" --embed-certs=true >/dev/null
kubectl config --kubeconfig="$KC" set-context "$NAME@k3s" \
  --cluster=k3s --user="$NAME" --namespace="$NS" >/dev/null
kubectl config --kubeconfig="$KC" use-context "$NAME@k3s" >/dev/null
chmod 600 "$KC" "$NAME.key"

echo "Utworzono users/$KC (grupa: $GROUP)"
echo "Sprawdzenie: kubectl --kubeconfig users/$KC auth whoami"
