# Kubernetes jako platforma dla wielu zespołów

Klaster k3s (oraz, jako drugie wdrożenie, Talos Linux), w którym zespoły `team-a` i `team-b` są od siebie odizolowane przez RBAC, ResourceQuota/LimitRange, NetworkPolicy, Pod Security Admission i polityki Kyverno. Skrypt testowy pokazuje izolację w dwóch wersjach: w naiwnej konfiguracji („przed") i po zabezpieczeniach („po").

## Wymagania

- Docker; [k3d](https://k3d.io) (k3s w Dockerze, domyślnie) `make cluster` pobiera sam do `~/bin`, albo [Multipass](https://multipass.run) (`make cluster-multipass`, około 7 GB RAM)
- dla Talosa: tylko Docker; `make cluster-talos` sam pobiera `talosctl` v1.11.6 do `~/bin`
- `kubectl`, `helm`, `openssl`, `make`, `python3`

Klaster k3d nie mapuje portów 80/443, więc nie koliduje z innymi klastrami w Dockerze. `cluster/setup-k3d.sh` dodaje `~/bin` do `PATH`.

## Uruchomienie

```bash
make cluster        # k3s w k3d: serwer + 2 agenty, agent-1 dedykowany dla team-b
export KUBECONFIG=$PWD/kubeconfig
make kyverno        # silnik Kyverno (bez polityk)

make naive          # scenariusz "przed"
make test-before    # wyniki -> results/przed.txt

make secure         # zabezpieczenia
make test-after     # wyniki -> results/po.txt
make evidence LABEL=k3s   # dowody: odmowy 403 z audit logu, raporty Kyverno -> results/dowody-k3s/
make demo           # pokaz krok po kroku do zrzutów ekranu (Enter = następny krok)

make users          # opcjonalnie: prawdziwi użytkownicy z certyfikatami
make destroy
```

Talos (cel 4): zamiast `make cluster` uruchomić `make cluster-talos`, dalej te same kroki (np. `make evidence LABEL=talos`). Oba klastry naraz nie zmieszczą się w 7–8 GB RAM, więc k3d najpierw zatrzymać (`~/bin/k3d cluster stop k3s-multitenancy`). Węzłami Talosa zarządza się przez `~/bin/talosctl-v1.11.6 --talosconfig talosconfig`.

## Struktura

| Katalog | Zawartość |
| --- | --- |
| `cluster/` | instalacja k3s (k3d lub Multipass; szyfrowanie Secrets, audit log) i Talosa (`setup-talos.sh`, łatki w `cluster/talos/`), Kyverno, odczyt audit logu, usuwanie klastra |
| `platform/rbac/` | rola `team-developer` (zespół) i `platform-admin` (platforma, bez `cluster-admin`) |
| `platform/tenant-base/` | szablon tenanta: RoleBinding, quota, LimitRange, NetworkPolicy |
| `platform/tenants/` | nakładki kustomize dla `team-a` i `team-b` (namespace, PSA `restricted`, grupa) |
| `platform/kyverno/` | zakaz tagu `latest`, przypięcie `team-b` do dedykowanego węzła |
| `scenarios/` | konfiguracja naiwna do porównania |
| `users/` | tworzenie użytkowników przez CertificateSigningRequest API |
| `tests/` | `test-isolation.sh`: RBAC, admission, sieć, podział na węzły; `collect-evidence.sh`: dowody do sprawozdania; `demo.sh`: pokaz do zrzutów ekranu |
| `docs/` | sprawozdanie |

## Model użytkowników

| Użytkownik | Grupa | Uprawnienia |
| --- | --- | --- |
| anna | `team-a-devs` | `team-developer` w `team-a` |
| bartek | `team-b-devs` | `team-developer` w `team-b` |
| magdalena | `platform-admins` | `platform-admin` w całym klastrze: zarządza izolacją, ale nie czyta Secrets |

Testy używają impersonacji (`--as`, `--as-group`), więc certyfikaty nie są do nich potrzebne. `make users` służy do pokazania pełnego procesu nadawania dostępu.

## Definition of Done

Cele uporządkowane według priorytetu. Prowadzący wymaga 2–4 celów; projekt jest skończony, gdy każdy cel spełnia swoje kryteria i spełnione są warunki wspólne. Cele odpowiadają tabeli celów w sprawozdaniu (`docs/szablon_sprawozdania/sprawozdanie.tex`).

**Cel 1. Izolacja zespołów na k3s**
- [x] `make cluster`, `make kyverno`: 3 węzły `Ready`, węzeł `team-b` z taintem `dedicated=team-b:NoSchedule`.
- [x] `make test-before` pokazuje, że samo RBAC (rola `edit`) nie wystarcza: FAIL w admission, sieci i podziale na węzły.
- [x] `make test-after`: 0 FAIL we wszystkich 27 testach (RBAC, admission, sieć, podział na węzły).
- [x] Dowody zebrane przez `make evidence`: odmowy z audit logu z przyczynami (RBAC, Pod Security, LimitRange, Kyverno) i raporty Kyverno w `results/dowody-k3s/`.

**Cel 2. Granica odpowiedzialności zespół vs platforma**
- [x] Testy `kubectl auth can-i`: `platform-admin` zarządza izolacją, ale nie czyta Secrets zespołów.
- [x] Macierz odpowiedzialności w sprawozdaniu, każdy wiersz poparty testem albo manifestem z `platform/` (rozdz. 4.4).

**Cel 3. Porównanie modeli podziału klastra**
- [x] Model „dedykowane węzły" wdrożony i sprawdzony testem (pody `team-b` tylko na swoim węźle).
- [x] Zestawienie w sprawozdaniu (rozdz. 6): namespace na zespół, dedykowane węzły, vcluster. Dla każdego: co izoluje, czego nie, złożoność, koszt.

**Cel 4. Wdrożenie platformy na Talos Linux i porównanie z k3s**
- [x] `make cluster-talos` stawia klaster Talos (control plane + 2 węzły, Calico, węzeł `team-b` z taintem) z repozytorium.
- [x] Te same manifesty z `platform/` bez zmian i `make test-after` na Talosie: 0 FAIL.
- [x] Zestawienie k3s vs Talos w sprawozdaniu (rozdz. 4.3 i 6): dostęp do węzła (SSH/powłoka), konfiguracja i jej dryf, aktualizacje, domyślne zabezpieczenia (PSA, szyfrowanie Secrets, audit log).

**Warunki wspólne**
- [x] Od zera do zielonych testów da się dojść samymi komendami z README: sprawdzone na czystym klonie z GitHuba (2026-12-20, komputer Filipa; przed 15/12, po 27/0, `make users` działa).
- [x] To samo na komputerze Jakuba (2026-12-20, Windows z Git Bash; po poprawkach w `test-isolation.sh`: wyścig kube-router, ścieżki MSYS2).
- [x] Sprawozdanie ma treść we wszystkich rozdziałach i zawiera wyniki „przed" i „po".
- [x] Ograniczenia opisane (rozdz. 7): wspólne jądro, OIDC, chmura publiczna, ograniczenia środowiska testowego (Docker na WSL2).
- [x] Wszystko zacommitowane i wypchnięte na `main` (repozytorium publiczne).

## Plan wykonania

Stan na 2026-12-20, wieczór.

| # | Krok | Stan |
| --- | --- | --- |
| 1 | **Klaster.** `make cluster`, `make kyverno`: 3 węzły `Ready`, `k3d-k3s-multitenancy-agent-1` z taintem `dedicated=team-b:NoSchedule`. | zrobione (k3d); Multipass nieprzetestowany |
| 2 | **Stan „przed".** `make naive`, `make test-before`. Samo RBAC nie wystarcza. | zrobione: 15 PASS / 12 FAIL |
| 3 | **Zabezpieczenia.** `make secure`, `make test-after`. | zrobione: 27 PASS / 0 FAIL |
| 4 | **Badanie podziałów.** Namespace vs dedykowane węzły (`team-b`) vs vcluster. | zrobione: wdrożenie i test węzłów dedykowanych, porównanie w rozdz. 6 |
| 5 | **Dowody.** `make evidence LABEL=<klaster>` → `results/dowody-<klaster>/`. | zrobione dla k3s i Talosa (lokalnie, `results/` jest poza gitem) |
| 6 | **Sprawozdanie.** `docs/szablon_sprawozdania/sprawozdanie.tex`. | zrobione: rozdziały 1–7 |
| 7 | **Talos** jako drugie wdrożenie platformy (cel 4). | zrobione: `make cluster-talos` 27 PASS / 0 FAIL, porównanie z k3s w rozdz. 4.3 i 6 |

## Do sprawdzenia

Sprawdzone na k3d: reguła `add-team-b-toleration` działa, test DNS jest stabilny po oczekiwaniu na zaprogramowanie polityk sieciowych (kilkanaście sekund po starcie poda).

Test sieciowy: przed utworzeniem podów testowych skrypt czeka, aż pody z poprzedniego przebiegu znikną (busybox ignoruje SIGTERM, więc bez tego nowy manifest trafiał do umierającego poda i testy sieci losowo padały). Po restarcie klastra trzeba odczekać około 2 minut na webhook Kyverno, inaczej odrzuca on wszystkie pody.

Sprawdzone na czystym klonie: `make users` wydaje certyfikaty przez CSR API, a dostęp z nich działa zgodnie z RBAC (`kubectl --kubeconfig users/anna.kubeconfig auth whoami`).

Jeszcze niesprawdzone:

- czy etykiety Traefika w k3s pasują do `allow-from-ingress` (`kubectl get pods -n kube-system --show-labels`); test sieciowy tego nie obejmuje,
- czy działa wariant z Multipassem (`make cluster-multipass`).

## Talos: wyniki (2026-12-20)

`make cluster-talos` (`talosctl cluster create --provisioner docker`), bez zmian w `platform/`:

- **Wersja.** Talos v1.14 nie startuje na jądrze WSL2 6.6 (montowanie `/etc` przez nowe API overlayfs kończy się błędem `FSCONFIG_SET_FD ... lowerdir+`). Talos v1.11.6 działa.
- **CNI.** Domyślny Flannel nie egzekwuje NetworkPolicy, więc w konfiguracji maszyny `cni: none` i Calico, jak przy kind.
- **Docker Desktop.** Sieć klastra (`10.5.0.0/24`) nie jest osiągalna z WSL; kubeconfig musi wskazywać port wystawiony na `127.0.0.1`.
- **Wyniki.** „Przed": 17 PASS / 10 FAIL (k3s: 15 / 12), bo Talos domyślnie wymusza Pod Security `baseline` w całym klastrze i odrzuca pody `privileged` i `hostNetwork` nawet w konfiguracji naiwnej. „Po": 27 PASS / 0 FAIL.
- **Audit log.** Polityka z `cluster/audit-policy.yaml` trafia do konfiguracji maszyn; log czyta `cluster/audit-log.sh` przez `talosctl read`.
- **Węzeł bez powłoki.** `docker exec <węzeł> sh` kończy się błędem: na węźle nie ma `sh` ani `bash`, zarządzanie tylko przez API `talosctl`.
