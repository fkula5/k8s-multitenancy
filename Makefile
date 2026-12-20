export KUBECONFIG ?= $(CURDIR)/kubeconfig

.PHONY: help cluster cluster-multipass kyverno naive secure test-before test-after users audit destroy

help:
	@echo "make cluster      - k3s w Dockerze (k3d): serwer + 2 agenty"
	@echo "make cluster-multipass - k3s na 3 maszynach Multipass (zamiast k3d)"
	@echo "make kyverno      - instalacja silnika Kyverno (Helm)"
	@echo "make naive        - scenariusz 'przed': namespace'y + rola edit"
	@echo "make test-before  - testy izolacji na scenariuszu naiwnym"
	@echo "make secure       - zabezpieczenia: RBAC, quoty, NetworkPolicy, PSA, Kyverno"
	@echo "make test-after   - testy izolacji po zabezpieczeniach"
	@echo "make users        - certyfikaty i kubeconfigi dla anna, bartek, magdalena"
	@echo "make audit        - ostatnie wpisy audit logu z odmowami"
	@echo "make destroy      - usunięcie klastra (k3d lub Multipass)"

cluster:
	cluster/setup-k3d.sh

cluster-multipass:
	cluster/setup-k3s.sh

kyverno:
	cluster/install-kyverno.sh

naive:
	kubectl apply -f scenarios/naive-namespaces.yaml -f scenarios/naive-rbac.yaml

test-before:
	tests/test-isolation.sh przed || true

secure:
	kubectl delete -f scenarios/naive-rbac.yaml --ignore-not-found
	kubectl apply -f platform/rbac/ -f platform/namespaces/
	kubectl apply -k platform/tenants/team-a
	kubectl apply -k platform/tenants/team-b
	kubectl apply -f platform/kyverno/

test-after:
	tests/test-isolation.sh po

users:
	users/create-user.sh anna team-a-devs team-a
	users/create-user.sh bartek team-b-devs team-b
	users/create-user.sh magdalena platform-admins

audit:
	docker exec k3d-k3s-multitenancy-server-0 grep '"code":403' /var/log/k3s-audit.log | tail -n 20

destroy:
	cluster/destroy-k3d.sh || true
	cluster/destroy-k3s.sh
