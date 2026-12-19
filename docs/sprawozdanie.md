# Kubernetes jako platforma dla wielu zespołów: sprawozdanie

## 1. Model zagrożeń

- Atakujący: nieostrożny lub złośliwy członek zespołu A z poprawnym dostępem do swojego namespace'u.
- Cele atakującego: odczyt danych zespołu B, zakłócenie jego pracy (zasoby, sieć), eskalacja uprawnień, wyjście poza kontener.
- Poza modelem: przejęcie węzła, przejęcie konta administratora platformy.

## 2. Architektura

Węzły, namespace'y, grupy użytkowników, przepływ żądania przez API server (uwierzytelnianie → RBAC → admission → etcd).

## 3. Konfiguracja

Najważniejsze fragmenty manifestów z `platform/` z uzasadnieniem.

## 4. Wyniki testów

Tabela „przed" i „po" (`results/przed.txt`, `results/po.txt`) z omówieniem każdej różnicy.

## 5. Podział odpowiedzialności

| Obszar | Zespół | Platforma |
| --- | --- | --- |
| Aplikacje, obrazy, Deploymenty | tak | nie |
| Secrets aplikacji | tak | nie (brak odczytu) |
| Namespace'y, quoty, LimitRange | nie | tak |
| NetworkPolicy bazowe | nie | tak |
| RBAC | nie | tak |
| Polityki Kyverno, Pod Security | nie | tak |
| Węzły, k3s, CNI, aktualizacje, audit log | nie | tak |

## 6. Badanie modeli podziału

Namespace na zespół, dedykowane węzły, (opcjonalnie) vcluster, osobny klaster: co izoluje każdy model, czego nie izoluje, koszt.

## 7. Ograniczenia i wnioski

Wspólne jądro, wspólny control plane, zasoby klastrowe. Możliwe rozszerzenia: gVisor/Kata, OIDC, Talos jako niezmienny system węzłów.
