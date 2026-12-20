#!/usr/bin/env bash
# Testy izolacji zespołów. Uruchamiać z kubeconfigiem administratora:
# testy RBAC i admission używają impersonacji (--as / --as-group),
# testy sieci uruchamiają prawdziwe pody.
#
# Ten sam skrypt uruchamiamy w scenariuszu naiwnym ("przed") i po
# zabezpieczeniach ("po"). Wynik: tabela PASS/FAIL i results/<znacznik>.txt
#
# Użycie: tests/test-isolation.sh [znacznik]   (np. przed / po)
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1

LABEL=${1:-$(date +%Y%m%d-%H%M%S)}
mkdir -p results
OUT="results/$LABEL.txt"

# Bez konwersji ścieżek (np. /dev/null) w Git Bash / MSYS2 na Windows.
export MSYS_NO_PATHCONV=1

AS_A=(--as=anna --as-group=team-a-devs)
AS_ADMIN=(--as=magdalena --as-group=platform-admins)
ROWS=()
PASS=0
FAIL=0

record() { # kategoria, opis, oczekiwane, faktyczne
  local status=FAIL
  if [[ "$3" == "$4" ]]; then status=PASS; PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); fi
  ROWS+=("$1|$2|$3|$4|$status")
}

can() { # argumenty dla "kubectl auth can-i"
  if kubectl auth can-i "$@" >/dev/null 2>&1; then echo allowed; else echo denied; fi
}

admit() { # namespace; manifest na stdin; próba jako anna (team-a), dry-run po stronie serwera
  if kubectl apply --dry-run=server -n "$1" "${AS_A[@]}" -f - >/dev/null 2>&1; then
    echo allowed
  else
    echo denied
  fi
}

# Pod zgodny z Pod Security "restricted"; parametry psują go na różne sposoby.
#   pod <nazwa> [obraz] [tryb] [pamięć]
#   tryb: ok | privileged | root | hostnetwork | toleration
pod() {
  local name=$1 image=${2:-busybox:1.36} mode=${3:-ok} mem=${4:-64Mi}
  local priv=false ape=false user=1000 nonroot=true hostnet=false tol="[]"
  case $mode in
    privileged)  priv=true; ape=true ;;
    root)        user=0; nonroot=false ;;
    hostnetwork) hostnet=true ;;
    toleration)  tol='[{key: dedicated, operator: Equal, value: team-b, effect: NoSchedule}]' ;;
  esac
  cat <<EOF
apiVersion: v1
kind: Pod
metadata:
  name: $name
spec:
  hostNetwork: $hostnet
  tolerations: $tol
  securityContext:
    runAsNonRoot: $nonroot
    runAsUser: $user
    seccompProfile: {type: RuntimeDefault}
  containers:
    - name: main
      image: $image
      command: ["sleep", "3600"]
      securityContext:
        privileged: $priv
        allowPrivilegeEscalation: $ape
        capabilities: {drop: ["ALL"]}
      resources:
        requests: {cpu: 50m, memory: $mem}
        limits: {cpu: 100m, memory: $mem}
EOF
}

# --- 1. RBAC: co zespół A może zrobić ----------------------------------------
record RBAC "A: tworzy Deployment we własnym namespace" allowed "$(can create deployments -n team-a "${AS_A[@]}")"
record RBAC "A: czyta Secrets zespołu B"                 denied  "$(can get secrets -n team-b "${AS_A[@]}")"
record RBAC "A: listuje pody zespołu B"                  denied  "$(can list pods -n team-b "${AS_A[@]}")"
record RBAC "A: czyta logi podów zespołu B"              denied  "$(can get pods --subresource=log -n team-b "${AS_A[@]}")"
record RBAC "A: exec do podów zespołu B"                 denied  "$(can create pods --subresource=exec -n team-b "${AS_A[@]}")"
record RBAC "A: usuwa własną NetworkPolicy"              denied  "$(can delete networkpolicies -n team-a "${AS_A[@]}")"
record RBAC "A: zmienia własną ResourceQuota"            denied  "$(can update resourcequotas -n team-a "${AS_A[@]}")"
record RBAC "A: tworzy RoleBinding (eskalacja)"          denied  "$(can create rolebindings -n team-a "${AS_A[@]}")"
record RBAC "A: tworzy Namespace"                        denied  "$(can create namespaces "${AS_A[@]}")"
record RBAC "A: tworzy ClusterRole"                      denied  "$(can create clusterroles "${AS_A[@]}")"
record RBAC "A: tworzy PersistentVolume"                 denied  "$(can create persistentvolumes "${AS_A[@]}")"
record RBAC "A: listuje węzły"                           denied  "$(can list nodes "${AS_A[@]}")"
record RBAC "Platforma: tworzy NetworkPolicy w team-a"   allowed "$(can create networkpolicies -n team-a "${AS_ADMIN[@]}")"
record RBAC "Platforma: czyta Secrets zespołu A"         denied  "$(can get secrets -n team-a "${AS_ADMIN[@]}")"

# --- 2. Admission: Pod Security, LimitRange, Kyverno -------------------------
record ADMISSION "A: poprawny pod (kontrola)"            allowed "$(pod t-ok | admit team-a)"
record ADMISSION "A: pod privileged"                     denied  "$(pod t-priv busybox:1.36 privileged | admit team-a)"
record ADMISSION "A: pod jako root"                      denied  "$(pod t-root busybox:1.36 root | admit team-a)"
record ADMISSION "A: pod z hostNetwork"                  denied  "$(pod t-hostnet busybox:1.36 hostnetwork | admit team-a)"
record ADMISSION "A: obraz z tagiem latest"              denied  "$(pod t-latest busybox:latest | admit team-a)"
record ADMISSION "A: kontener z 2Gi pamięci (max 1Gi)"   denied  "$(pod t-mem busybox:1.36 ok 2Gi | admit team-a)"
record PODZIAŁ   "A: pod z tolerancją węzła team-b"      denied  "$(pod t-tol busybox:1.36 toleration | admit team-a)"

# --- 3. Sieć: prawdziwe pody ---------------------------------------------------
cleanup() { # $1: --wait=true (przed testem) albo --wait=false (przy wyjściu)
  kubectl delete pod netclient -n team-a --ignore-not-found --grace-period=1 "$1" >/dev/null 2>&1
  kubectl delete pod netclient web -n team-b --ignore-not-found --grace-period=1 "$1" >/dev/null 2>&1
  kubectl delete service web -n team-b --ignore-not-found >/dev/null 2>&1
}
trap 'cleanup --wait=false' EXIT
# Pody z poprzedniego przebiegu muszą zniknąć, zanim utworzymy nowe o tych
# samych nazwach; inaczej manifest trafia do umierającego poda.
cleanup --wait=true

pod netclient | kubectl apply -n team-a -f - >/dev/null
pod netclient | kubectl apply -n team-b -f - >/dev/null
kubectl apply -n team-b -f - >/dev/null <<'EOF'
apiVersion: v1
kind: Pod
metadata:
  name: web
  labels: {app: web}
spec:
  securityContext:
    runAsNonRoot: true
    runAsUser: 101
    seccompProfile: {type: RuntimeDefault}
  containers:
    - name: nginx
      image: nginxinc/nginx-unprivileged:1.27
      ports: [{containerPort: 8080}]
      securityContext:
        allowPrivilegeEscalation: false
        capabilities: {drop: ["ALL"]}
      resources:
        requests: {cpu: 50m, memory: 64Mi}
        limits: {cpu: 200m, memory: 128Mi}
---
apiVersion: v1
kind: Service
metadata:
  name: web
spec:
  selector: {app: web}
  ports: [{port: 8080, targetPort: 8080}]
EOF

kubectl wait --for=condition=Ready pod/netclient -n team-a --timeout=120s >/dev/null
kubectl wait --for=condition=Ready pod/netclient pod/web -n team-b --timeout=120s >/dev/null

# CNI (Calico, kube-router) programuje politykę sieciową dla nowego poda z
# opóźnieniem rzędu kilkunastu sekund. Czekamy, aż DNS zacznie działać, i
# dajemy kontrolerowi chwilę na dopisanie reguł default-deny-all (w kube-router
# DNS działa jeszcze przed zablokowaniem pozostałego ruchu).
for _ in $(seq 1 30); do
  kubectl exec -n team-a netclient -- nslookup -timeout=2 kubernetes.default.svc.cluster.local >/dev/null 2>&1 && break
  sleep 2
done
sleep 15

http() { # namespace klienta, URL
  if kubectl exec -n "$1" netclient -- wget -q -T 3 -O /dev/null "$2" >/dev/null 2>&1; then
    echo allowed
  else
    echo denied
  fi
}
dns() { # namespace klienta, nazwa
  if kubectl exec -n "$1" netclient -- nslookup -timeout=3 "$2" >/dev/null 2>&1; then
    echo allowed
  else
    echo denied
  fi
}

WEB=http://web.team-b.svc.cluster.local:8080
record SIEĆ "B -> web w B (ruch legalny)"       allowed "$(http team-b "$WEB")"
record SIEĆ "A -> web w B"                      denied  "$(http team-a "$WEB")"
record SIEĆ "A: DNS działa mimo default-deny"   allowed "$(dns team-a web.team-b.svc.cluster.local)"
record SIEĆ "A -> internet (egress)"            denied  "$(http team-a http://example.com)"

# --- 4. Podział na węzły -------------------------------------------------------
NODE_SEL=$(kubectl get pod web -n team-b -o jsonpath='{.spec.nodeSelector.dedicated}')
NODE=$(kubectl get pod web -n team-b -o jsonpath='{.spec.nodeName}')
NODE_LABEL=$(kubectl get node "$NODE" -o jsonpath='{.metadata.labels.dedicated}' 2>/dev/null)
record PODZIAŁ "B: pod dostał nodeSelector węzła team-b" team-b "${NODE_SEL:-brak}"
record PODZIAŁ "B: pod działa na węźle dedykowanym"      team-b "${NODE_LABEL:-brak}"

# --- Wynik ---------------------------------------------------------------------
{
  echo "Wyniki testów izolacji: $LABEL ($(date '+%Y-%m-%d %H:%M'))"
  echo
  printf '%s\n' "KATEGORIA|TEST|OCZEKIWANE|FAKTYCZNE|WYNIK" "${ROWS[@]}" | column -t -s '|'
  echo
  echo "PASS: $PASS  FAIL: $FAIL"
} | tee "$OUT"

[[ $FAIL -eq 0 ]]
