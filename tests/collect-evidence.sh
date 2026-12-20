#!/usr/bin/env bash
# Zbiera dowody do sprawozdania z działającego klastra:
#   - odmowy z audit logu: 403 (RBAC, Pod Security, LimitRange) i 400
#     (webhook Kyverno), surowe wpisy i zestawienie z przyczynami,
#   - raporty polityk Kyverno (policyreport) i listę polityk,
#   - kopię wyników testów izolacji, jeśli są.
# Uruchamiać po `make test-after`. Wynik: results/dowody-<znacznik>/
#
# Użycie: tests/collect-evidence.sh [znacznik]   (np. k3s / talos)
set -euo pipefail
cd "$(dirname "$0")/.." || exit 1
# Bez konwersji ścieżek (np. /var/log w docker exec) w Git Bash / MSYS2 na Windows.
export MSYS_NO_PATHCONV=1

LABEL=${1:-$(date +%Y%m%d-%H%M%S)}
OUT="results/dowody-$LABEL"
mkdir -p "$OUT"

echo "==> Prawdziwe żądania, które RBAC ma odrzucić (trafiają do audit logu jako 403)"
# Testy izolacji używają `kubectl auth can-i`, które nie zostawia w logu 403.
# Tu wykonujemy te operacje naprawdę, jako anna (team-a) i magdalena (platforma).
AS_A=(--as=anna --as-group=team-a-devs)
AS_ADMIN=(--as=magdalena --as-group=platform-admins)
try() { # opis, polecenie...
  local desc=$1; shift
  if "$@" >/dev/null 2>&1; then echo "  DOZWOLONE  $desc"; else echo "  ODMOWA     $desc"; fi
}
{
  try "anna: odczyt Secrets team-b"          kubectl get secrets -n team-b "${AS_A[@]}"
  try "anna: lista podów team-b"             kubectl get pods -n team-b "${AS_A[@]}"
  try "anna: usunięcie NetworkPolicy team-a" kubectl delete networkpolicy default-deny-all -n team-a --dry-run=server "${AS_A[@]}"
  try "anna: lista węzłów"                   kubectl get nodes "${AS_A[@]}"
  try "magdalena: odczyt Secrets team-a"     kubectl get secrets -n team-a "${AS_ADMIN[@]}"
} | tee "$OUT/proby-rbac.txt"
sleep 2

echo "==> Audit log: odmowy (403 z RBAC/PSA/LimitRange, 400 z webhooka Kyverno)"
cluster/audit-log.sh | grep -E '"code":403|admission webhook .* denied the request' > "$OUT/audit-odmowy.jsonl" || true
python3 - "$OUT/audit-odmowy.jsonl" > "$OUT/audit-odmowy-zestawienie.txt" <<'PY'
import collections, json, sys
rows = collections.Counter()
for line in open(sys.argv[1]):
    try:
        e = json.loads(line)
    except ValueError:
        continue
    ref = e.get("objectRef", {})
    imp = e.get("impersonatedUser", {})
    user = imp.get("username") or e.get("user", {}).get("username", "?")
    # Konta systemowe (np. kontrolery przy tworzeniu namespace'ów) to szum.
    if user.startswith("system:"):
        continue
    res = ref.get("resource", "?") + ("/" + ref["subresource"] if ref.get("subresource") else "")
    rows[(user, e.get("verb", "?"), res, ref.get("namespace", "-"))] += 1
print(f"{'UŻYTKOWNIK':<12} {'OPERACJA':<8} {'ZASÓB':<28} {'NAMESPACE':<10} LICZBA")
for (user, verb, res, ns), n in sorted(rows.items()):
    print(f"{user:<12} {verb:<8} {res:<28} {ns:<10} {n}")
print(f"\nRazem odmów: {sum(rows.values())}")

# Kto odrzucił żądanie: RBAC, Pod Security, LimitRange/quota czy Kyverno.
reasons = collections.Counter()
for line in open(sys.argv[1]):
    try:
        e = json.loads(line)
    except ValueError:
        continue
    imp = e.get("impersonatedUser", {})
    if (imp.get("username") or e.get("user", {}).get("username", "")).startswith("system:"):
        continue
    msg = e.get("responseStatus", {}).get("message", "")
    if "kyverno" in msg.lower() or "admission webhook" in msg:
        why = "Kyverno: " + ("tag latest" if "latest" in msg else "węzeł team-b" if "team-b" in msg else "inna polityka")
    elif "violates PodSecurity" in msg:
        why = "Pod Security Admission (restricted/baseline)"
    elif "maximum" in msg or "LimitRange" in msg or "exceeded quota" in msg:
        why = "LimitRange / ResourceQuota"
    elif "forbidden: User" in msg or "cannot" in msg:
        why = "RBAC"
    else:
        why = "inne: " + msg[:60]
    reasons[why] += 1
print("\nPRZYCZYNA ODMOWY" + " " * 30 + "LICZBA")
for why, n in reasons.most_common():
    print(f"{why:<46} {n}")
PY

echo "==> Kyverno: polityki i raporty"
# Raporty dotyczą istniejących zasobów; pody testowe są usuwane po teście,
# więc odmowy Kyverno najlepiej widać w zestawieniu przyczyn z audit logu.
kubectl get clusterpolicy -o wide > "$OUT/kyverno-polityki.txt" 2>&1 || true
kubectl get policyreport -A -o wide > "$OUT/kyverno-policyreport.txt" 2>&1 || true
kubectl get policyreport -A -o yaml > "$OUT/kyverno-policyreport.yaml" 2>&1 || true

echo "==> Stan klastra"
kubectl get nodes -o wide --show-labels > "$OUT/wezly.txt" 2>&1
kubectl get ns --show-labels > "$OUT/namespace.txt" 2>&1
cp results/przed.txt results/po.txt "$OUT/" 2>/dev/null || true

cat "$OUT/audit-odmowy-zestawienie.txt"
echo
echo "Dowody zapisane w $OUT/"
ls "$OUT"
