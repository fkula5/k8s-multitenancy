#!/usr/bin/env bash
# Instaluje silnik Kyverno (bez polityk; polityki nakłada `make secure`).
set -euo pipefail
helm repo add kyverno https://kyverno.github.io/kyverno/ >/dev/null 2>&1 || true
helm repo update kyverno
# Wersja przypięta: od Kyverno v1.20 (chart 3.10) polityki kyverno.io/v1
# ClusterPolicy nie są już wykonywane ani przyjmowane.
helm upgrade --install kyverno kyverno/kyverno --version 3.9.2 \
  --namespace kyverno --create-namespace --wait
kubectl get pods -n kyverno
