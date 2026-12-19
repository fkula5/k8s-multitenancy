#!/usr/bin/env bash
# Instaluje silnik Kyverno (bez polityk; polityki nakłada `make secure`).
set -euo pipefail
helm repo add kyverno https://kyverno.github.io/kyverno/ >/dev/null 2>&1 || true
helm repo update kyverno
helm upgrade --install kyverno kyverno/kyverno \
  --namespace kyverno --create-namespace --wait
kubectl get pods -n kyverno
