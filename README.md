# Kubernetes jako platforma dla wielu zespołów

Klaster kind (Kubernetes w Dockerze) z Calico, w którym zespoły `team-a` i `team-b` są od siebie odizolowane przez RBAC, ResourceQuota/LimitRange, NetworkPolicy, Pod Security Admission i polityki Kyverno. Skrypt testowy pokazuje izolację w dwóch wersjach: w naiwnej konfiguracji („przed") i po zabezpieczeniach („po").

## Wymagania

- Docker, [kind](https://kind.sigs.k8s.io)
- `kubectl`, `helm`, `openssl`, `make`

Klaster nie mapuje portów 80/443, więc nie koliduje z innymi klastrami kind na tej samej maszynie.

## Uruchomienie

```bash
make cluster        # kind + Calico: control-plane + 2 węzły, worker2 dedykowany dla team-b
export KUBECONFIG=$PWD/kubeconfig
make kyverno        # silnik Kyverno (bez polityk)

make naive          # scenariusz "przed"
make test-before    # wyniki -> results/przed.txt

make secure         # zabezpieczenia
make test-after     # wyniki -> results/po.txt

make users          # opcjonalnie: prawdziwi użytkownicy z certyfikatami
make destroy
```

## Struktura

| Katalog | Zawartość |
| --- | --- |
| `cluster/` | klaster kind (Calico, audit log), Kyverno, usuwanie klastra |
| `platform/rbac/` | rola `team-developer` (zespół) i `platform-admin` (platforma, bez `cluster-admin`) |
| `platform/tenant-base/` | szablon tenanta: RoleBinding, quota, LimitRange, NetworkPolicy |
| `platform/tenants/` | nakładki kustomize dla `team-a` i `team-b` (namespace, PSA `restricted`, grupa) |
| `platform/kyverno/` | zakaz tagu `latest`, przypięcie `team-b` do dedykowanego węzła |
| `scenarios/` | konfiguracja naiwna do porównania |
| `users/` | tworzenie użytkowników przez CertificateSigningRequest API |
| `tests/` | `test-isolation.sh`: RBAC, admission, sieć, podział na węzły |
| `docs/` | sprawozdanie |

## Model użytkowników

| Użytkownik | Grupa | Uprawnienia |
| --- | --- | --- |
| anna | `team-a-devs` | `team-developer` w `team-a` |
| bartek | `team-b-devs` | `team-developer` w `team-b` |
| magdalena | `platform-admins` | `platform-admin` w całym klastrze: zarządza izolacją, ale nie czyta Secrets |

Testy używają impersonacji (`--as`, `--as-group`), więc certyfikaty nie są do nich potrzebne. `make users` służy do pokazania pełnego procesu nadawania dostępu.

## Plan wykonania

1. **Klaster.** `make cluster`, `make kyverno`. Sprawdzić, że wszystkie 3 węzły są `Ready`, a `multitenancy-worker2` ma taint `dedicated=team-b:NoSchedule`.
2. **Stan „przed".** `make naive`, `make test-before`. Oczekiwane: RBAC częściowo działa (rola `edit`), reszta testów kończy się FAIL. To pokazuje, że samo RBAC nie wystarcza.
3. **Zabezpieczenia.** `make secure`, `make test-after`. Każdy FAIL to luka do wyjaśnienia lub naprawy.
4. **Badanie podziałów.** Porównać izolację na poziomie namespace'u z dedykowanymi węzłami (`team-b`). Opcjonalnie dodać vcluster jako trzeci model i opisać, co każdy z nich chroni, a czego nie.
5. **Dowody.** Wyniki z `results/`, odmowy z audit logu (`make audit`), `kubectl get policyreport -A` z Kyverno.
6. **Sprawozdanie.** `docs/sprawozdanie.md`.

## Do sprawdzenia przy pierwszym uruchomieniu

Tych rzeczy nie dało się sprawdzić bez działającego klastra:

- czy reguła `add-team-b-toleration` (JSON Patch `/spec/tolerations/-`) działa na tworzonych podach; jeśli nie, przepisać ją na `foreach`,
- `allow-from-ingress` zakłada Traefika w `kube-system`, którego kind nie ma; przy ingress-nginx trzeba zmienić selektor,
- czy `nslookup` z busyboxa wraca szybko; jeśli test DNS jest niestabilny, użyć obrazu z `dig`,
- czy podpisywanie CSR działa na klastrze kind (`make users`).
