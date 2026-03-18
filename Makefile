# ShopScale - OpenShift Autoscaling Demo
#
# Usage:
#   make setup CLUSTER=my-cluster     # Full setup: prereqs + build + deploy
#   make deploy CLUSTER=my-cluster    # Deploy only (images already built)
#   make build CLUSTER=my-cluster     # Build and push images only
#   make status CLUSTER=my-cluster    # Show cluster status
#   make clean CLUSTER=my-cluster     # Tear down everything
#
# To create a new cluster config:
#   make new-cluster CLUSTER=my-cluster

SHELL := /bin/bash
export PATH := $(HOME)/bin:$(PATH)

CLUSTER ?= example
STAGE ?= demo-start
USERS ?= 100
SPAWN_RATE ?= 5

export CLUSTER

.PHONY: help operators new-cluster setup prereqs build deploy status load vpa ab-test observe clean verify

help: ## Show this help
	@grep -E '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-18s\033[0m %s\n", $$1, $$2}'

operators: ## Install required OpenShift operators (run once per cluster)
	./scripts/00-install-operators.sh

new-cluster: ## Create a new cluster config from the example template
	@if [ -d deploy/overlays/clusters/$(CLUSTER) ]; then \
		echo "Error: deploy/overlays/clusters/$(CLUSTER) already exists"; exit 1; \
	fi
	cp -r deploy/overlays/clusters/example deploy/overlays/clusters/$(CLUSTER)
	@echo "Created deploy/overlays/clusters/$(CLUSTER)/"
	@echo "Edit these files:"
	@echo "  deploy/overlays/clusters/$(CLUSTER)/cluster.env         - namespace, registry"
	@echo "  deploy/overlays/clusters/$(CLUSTER)/kustomization.yaml  - stage, image overrides"

setup: prereqs build deploy verify ## Full setup: prereqs → build → deploy → verify

prereqs: ## Check prerequisites
	./scripts/00-prereqs-check.sh

build: ## Build and push images
	./scripts/01-build-images.sh

deploy: ## Deploy to cluster using cluster overlay
	./scripts/02-deploy-base.sh

status: ## Show deployment status
	@. ./scripts/common.sh && \
	echo "" && \
	echo "Cluster: $(CLUSTER)" && \
	echo "Namespace: $${NAMESPACE}" && \
	echo "" && \
	oc get pods -n "$${NAMESPACE}" && \
	echo "" && \
	oc get hpa -n "$${NAMESPACE}" 2>/dev/null && \
	echo "" && \
	oc get vpa -n "$${NAMESPACE}" 2>/dev/null; \
	echo "" && \
	oc get vm -n "$${NAMESPACE}" 2>/dev/null; true

load: ## Start load generator (USERS=100 SPAWN_RATE=5)
	./scripts/04-start-load.sh $(USERS) $(SPAWN_RATE)

vpa: ## Show VPA recommendations
	./scripts/03-show-vpa.sh

ab-test: ## Run A/B test weight shifting
	./scripts/05-ab-test.sh

observe: ## Show observability URLs and status
	./scripts/06-observe.sh

verify: ## Smoke test the deployment
	@. ./scripts/common.sh && \
	echo "Verifying deployment..." && \
	ROUTE_URL=$$(get_route_url) && \
	echo "Route: $${ROUTE_URL}" && \
	HTTP_CODE=$$(curl -sk -o /dev/null -w '%{http_code}' "$${ROUTE_URL}" 2>/dev/null) && \
	if [ "$${HTTP_CODE}" = "200" ]; then \
		echo "✓ Storefront is accessible (HTTP $${HTTP_CODE})"; \
	else \
		echo "✗ Storefront returned HTTP $${HTTP_CODE} (may still be starting up)"; \
	fi && \
	echo "" && \
	PODS_READY=$$(oc get pods -n "$${NAMESPACE}" --no-headers 2>/dev/null | grep -c "Running") && \
	PODS_TOTAL=$$(oc get pods -n "$${NAMESPACE}" --no-headers 2>/dev/null | wc -l | tr -d ' ') && \
	echo "Pods: $${PODS_READY}/$${PODS_TOTAL} running"

clean: ## Tear down the demo
	./scripts/07-cleanup.sh

render: ## Render Kustomize output without applying (dry run)
	kubectl kustomize deploy/overlays/clusters/$(CLUSTER)
