#!/usr/bin/env bash
# Pokaz izolacji krok po kroku, do zrzutów ekranu do sprawozdania.
# Uruchamiać po `make secure` (najlepiej też po `make test-before`,
# `make test-after` i `make evidence`, żeby były wyniki do pokazania).
#
# Użycie: tests/demo.sh            (Enter przechodzi do kolejnego kroku)
#         DEMO_NOPAUSE=1 tests/demo.sh   (bez pauz)
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
# Bez konwersji ścieżek (np. /var/log w docker exec) w Git Bash / MSYS2 na Windows.
export MSYS_NO_PATHCONV=1

B=$'\033[1m'; DIM=$'\033[2m'; CY=$'\033[36m'; GR=$'\033[32m'; RD=$'\033[31m'; N=$'\033[0m'
AS_A=(--as=anna --as-group=team-a-devs)
AS_B=(--as=bartek --as-group=team-b-devs)
AS_ADMIN=(--as=magdalena --as-group=platform-admins)

step() { # numer, tytuł, opis
  [[ -n ${DEMO_NOPAUSE:-} ]] || { printf '\n%s[Enter: dalej]%s' "$DIM" "$N"; read -r _; }
  clear 2>/dev/null || true
  printf '%s══ %s. %s ══%s\n%s%s%s\n' "$CY$B" "$1" "$2" "$N" "$DIM" "$3" "$N"
}

show() { # opis polecenia widoczny na ekranie, potem polecenie
  printf '\n%s$ %s%s\n' "$B" "$1" "$N"; shift
  "$@" 2>&1 | grep -v -e '^Warning:' -e '^$'
}

# Próba, która ma się nie udać: wypisuje komunikat odmowy na czerwono.
deny() { # opis, polecenie...
  local desc=$1; shift
  printf '\n%s$ %s%s\n' "$B" "$desc" "$N"
  local out
  if out=$("$@" 2>&1); then
    printf '%sDOZWOLONE (nieoczekiwane):%s %s\n' "$RD$B" "$N" "$out"
  else
    # Bez powtarzalnych przedrostków, żeby na ekranie została sama przyczyna.
    out=$(grep -v '^Warning:' <<<"$out" | tr -s '\n' ' ' | sed -E \
      -e 's/Error from server( \([A-Za-z]+\))?: //' \
      -e 's/error when creating "STDIN": //' \
      -e 's/error: failed to create rolebinding: //' \
      -e 's/admission webhook "[^"]*" denied the request: resource [^ ]+ was blocked due to the following policies /Kyverno: /')
    printf '%sODMOWA%s  %s\n' "$GR$B" "$N" "$(cut -c1-320 <<<"$out")"
  fi
}

pod() { # nazwa, obraz, tryb: ok | privileged | toleration, pamięć
  local priv=false ape=false tol="[]"
  case ${3:-ok} in
    privileged) priv=true; ape=true ;;
    toleration) tol='[{key: dedicated, operator: Equal, value: team-b, effect: NoSchedule}]' ;;
  esac
  cat <<EOF
apiVersion: v1
kind: Pod
metadata: {name: $1}
spec:
  tolerations: $tol
  securityContext: {runAsNonRoot: true, runAsUser: 1000, seccompProfile: {type: RuntimeDefault}}
  containers:
    - name: main
      image: $2
      command: ["sleep", "3600"]
      securityContext: {privileged: $priv, allowPrivilegeEscalation: $ape, capabilities: {drop: ["ALL"]}}
      resources: {requests: {cpu: 50m, memory: ${4:-64Mi}}, limits: {cpu: 100m, memory: ${4:-64Mi}}}
EOF
}
apply_as_anna() { pod "$@" | kubectl apply --dry-run=server -n team-a "${AS_A[@]}" -f -; }

# ---------------------------------------------------------------------------
step 1 "Klaster i węzły" \
  "Trzy węzły; węzeł z etykietą dedicated=team-b ma taint, więc obce pody na nim nie wylądują."
show "kubectl get nodes -L dedicated" kubectl get nodes -L dedicated
show "kubectl get nodes -o custom-columns=WĘZEŁ,TAINT,WARTOŚĆ,EFEKT" \
  kubectl get nodes -o 'custom-columns=WĘZEŁ:.metadata.name,TAINT:.spec.taints[*].key,WARTOŚĆ:.spec.taints[*].value,EFEKT:.spec.taints[*].effect'

step 2 "Namespace'y zespołów" \
  "Każdy zespół ma swój namespace z profilem Pod Security 'restricted' i etykietą role=tenant."
show "kubectl get ns -L role,pod-security.kubernetes.io/enforce" \
  kubectl get ns team-a team-b platform -L role,pod-security.kubernetes.io/enforce
show "kubectl describe resourcequota team-quota -n team-a" \
  kubectl describe resourcequota team-quota -n team-a
show "kubectl get networkpolicy -n team-a" kubectl get networkpolicy -n team-a

step 3 "RBAC: co wolno zespołowi A (anna)" \
  "Anna działa we własnym namespace, ale nie widzi zespołu B i nie zdejmie własnej izolacji."
show "kubectl auth can-i --list -n team-a --as=anna   (fragment)" \
  bash -c "kubectl auth can-i --list -n team-a ${AS_A[*]} | grep -E 'Resources|deployments.apps|secrets |networkpolicies|resourcequotas|rolebindings' "
deny "kubectl get secrets -n team-b --as=anna" kubectl get secrets -n team-b "${AS_A[@]}"
deny "kubectl get pods -n team-b --as=anna" kubectl get pods -n team-b "${AS_A[@]}"
deny "kubectl delete networkpolicy default-deny-all -n team-a --as=anna" \
  kubectl delete networkpolicy default-deny-all -n team-a --dry-run=server "${AS_A[@]}"
deny "kubectl create rolebinding ... -n team-a --as=anna   (eskalacja)" \
  kubectl create rolebinding eskalacja --clusterrole=admin --group=team-a-devs -n team-a --dry-run=server "${AS_A[@]}"

step 4 "RBAC: administrator platformy (magdalena)" \
  "Platforma zarządza izolacją zespołów, ale nie czyta ich Secrets."
deny "kubectl get secrets -n team-a --as=magdalena" kubectl get secrets -n team-a "${AS_ADMIN[@]}"
show "kubectl auth can-i create networkpolicies -n team-a --as=magdalena" \
  kubectl auth can-i create networkpolicies -n team-a "${AS_ADMIN[@]}"
show "kubectl auth can-i patch nodes --as=magdalena" kubectl auth can-i patch nodes "${AS_ADMIN[@]}"

step 5 "Admission: Pod Security, LimitRange, Kyverno" \
  "Pody łamiące zasady są odrzucane przy tworzeniu; każdy mechanizm ma własny komunikat."
deny "anna tworzy pod privileged            -> Pod Security" apply_as_anna t-priv busybox:1.36 privileged
deny "anna tworzy kontener z 2Gi pamięci    -> LimitRange" apply_as_anna t-mem busybox:1.36 ok 2Gi
deny "anna tworzy pod z obrazem :latest     -> Kyverno" apply_as_anna t-latest busybox:latest
deny "anna tworzy pod z tolerancją team-b   -> Kyverno" apply_as_anna t-tol busybox:1.36 toleration
show "anna tworzy poprawny pod (kontrola)" apply_as_anna t-ok busybox:1.36

step 6 "Podział na węzły: team-b na dedykowanym węźle" \
  "Bartek nie pisze nic o węzłach; Kyverno sam dopisuje nodeSelector i tolerancję."
kubectl delete pod demo-b -n team-b --ignore-not-found --grace-period=1 >/dev/null 2>&1
show "bartek: kubectl run demo-b -n team-b (zwykły pod, bez nodeSelector)" \
  bash -c "$(declare -f pod); pod demo-b busybox:1.36 | kubectl apply -n team-b ${AS_B[*]} -f -"
kubectl wait --for=condition=Ready pod/demo-b -n team-b --timeout=90s >/dev/null 2>&1
show "kubectl get pod demo-b -n team-b -o wide" kubectl get pod demo-b -n team-b -o wide
show "kubectl get pod demo-b -n team-b -o jsonpath='{.spec.nodeSelector}'" \
  kubectl get pod demo-b -n team-b -o jsonpath='{.spec.nodeSelector}{"\n"}'
kubectl delete pod demo-b -n team-b --grace-period=1 --wait=false >/dev/null 2>&1

step 7 "Wyniki testów izolacji: przed i po" \
  "Ten sam zestaw 27 testów w konfiguracji naiwnej i zabezpieczonej (tests/test-isolation.sh)."
for f in results/przed.txt results/po.txt; do
  if [[ -f $f ]]; then
    show "cat $f" sed -e "s/ FAIL$/ ${RD}FAIL${N}/" -e "s/ PASS$/ ${GR}PASS${N}/" "$f"
  else
    printf '\n%sBrak %s: uruchom najpierw make test-before / make test-after.%s\n' "$DIM" "$f" "$N"
  fi
done

step 8 "Audit log: kto próbował i co zostało odrzucone" \
  "Zestawienie z make evidence: odmowy z audit logu API servera z przyczyną."
LATEST=$(ls -td results/dowody-*/ 2>/dev/null | head -n1)
if [[ -n $LATEST && -f $LATEST/audit-odmowy-zestawienie.txt ]]; then
  show "cat ${LATEST}audit-odmowy-zestawienie.txt" cat "${LATEST}audit-odmowy-zestawienie.txt"
else
  printf '\n%sBrak zestawienia: uruchom najpierw make evidence.%s\n' "$DIM" "$N"
fi

# Talos: tylko jeśli działa klaster Talos.
CP=talos-multitenancy-controlplane-1
if [[ "$(docker inspect -f '{{.State.Running}}' $CP 2>/dev/null)" == true ]]; then
  step 9 "Talos: węzeł bez powłoki" \
    "Na węźle Talosa nie ma sh ani SSH; węzłem zarządza się tylko przez API (talosctl)."
  deny "docker exec talos-multitenancy-worker-1 sh" docker exec talos-multitenancy-worker-1 sh -c true
  CP_IP=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' $CP)
  show "talosctl -n $CP_IP services" \
    "$HOME/bin/talosctl-${TALOS_VERSION:-v1.11.6}" --talosconfig talosconfig -n "$CP_IP" services
  printf '\n%sPanel na żywo: ~/bin/talosctl-v1.11.6 --talosconfig talosconfig -n %s dashboard%s\n' "$DIM" "$CP_IP" "$N"
fi

printf '\n%sKoniec pokazu.%s\n' "$CY$B" "$N"
