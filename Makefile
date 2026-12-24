.DEFAULT_GOAL := help
.PHONY: help up gitops test chaos drift grafana prometheus down

help: ## Show this list
	@grep -E '^[a-z]+:.*##' $(MAKEFILE_LIST) | awk -F':.*## ' '{printf "  make %-11s %s\n", $$1, $$2}'

up: ## Create the cluster, monitoring and app from this folder
	bash scripts/up.sh

gitops: ## Hand the app over to Argo CD (needs this repo on GitHub, CI green)
	bash scripts/gitops.sh

test: ## Run the app tests and linter
	ruff check . && ruff format --check . && pytest -q

chaos: ## Break things and time the recovery: make chaos FAULT=crash|hang|unready|errors|all
	bash scripts/chaos.sh $(or $(FAULT),all)

drift: ## Delete the Service by hand and time how long Argo CD takes to restore it
	bash scripts/chaos.sh drift

grafana: ## Open Grafana on http://localhost:3000
	@echo "user: admin"; printf "password: "
	@kubectl -n monitoring get secret monitoring-grafana -o jsonpath='{.data.admin-password}' | base64 -d; echo
	kubectl -n monitoring port-forward svc/monitoring-grafana 3000:80

prometheus: ## Open Prometheus on http://localhost:9090/alerts
	kubectl -n monitoring port-forward svc/monitoring-kube-prometheus-prometheus 9090:9090

down: ## Delete the cluster
	kind delete cluster --name selfheal
