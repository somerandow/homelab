# Makefile for deploying the Flux Operator

# Prerequisites:
# - Kubectl
# - Helm
# - Flux CLI

SHELL = /usr/bin/env bash -o pipefail
.SHELLFLAGS = -ec

REPOSITORY ?= https://github.com/somerandow/fleet
REGISTRY ?= ghcr.io/somerandow/fleet

.PHONY: all
all: push bootstrap-staging

##@ General

.PHONY: help
help: ## Display this help.
	@awk 'BEGIN {FS = ":.*##"; printf "\nUsage:\n  make \033[36m<target>\033[0m\n"} /^[a-zA-Z_0-9-]+:.*?##/ { printf "  \033[36m%-15s\033[0m %s\n", $$1, $$2 } /^##@/ { printf "\n\033[1m%s\033[0m\n", substr($$0, 5) } ' $(MAKEFILE_LIST)

##@ Artifacts

push: ## Push the Kubernetes manifests to Github Container Registry.
	flux push artifact oci://$(REGISTRY):latest \
	  --path=./ \
	  --source=$(REPOSITORY) \
	  --revision="$$(git branch --show-current)@sha1:$$(git rev-parse HEAD)"

##@ Kind
kind-up:
	KIND_EXPERIMENTAL_PROVIDER=podman \
		kind create cluster --name local-sandbox --kubeconfig=.kubeconfig
	KUBECONFIG=.kubeconfig kubectl cluster-info
	echo "export KIND_EXPERIMENTAL_PROVIDER=podman; export KUBECONFIG=.kubeconfig" > .env

kind-down:
	KIND_EXPERIMENTAL_PROVIDER=podman \
		kind delete cluster --name local-sandbox --kubeconfig=.kubeconfig
	rm .env

##@ Flux

bootstrap-namespace:
	@echo -e "apiVersion: v1\nkind: Namespace\nmetadata:\n  name: flux-system" | \
		kubectl apply -f -

bootstrap-token:
	@test $${GITHUB_TOKEN?Environment variable not set}
	kubectl -n flux-system create secret docker-registry ghcr-auth \
		--docker-server=ghcr.io \
		--docker-username=flux \
		--docker-password=$$GITHUB_TOKEN

bootstrap-local: bootstrap-namespace bootstrap-token
	helm upgrade --install flux-operator oci://ghcr.io/controlplaneio-fluxcd/charts/flux-operator \
	  --namespace flux-system \
	  -f clusters/sandbox/flux-system/flux-operator-values.yaml \
	  --wait

	kubectl apply -f clusters/sandbox/flux-system/flux-instance.yaml

	kubectl -n flux-system wait fluxinstance/flux --for=condition=Ready --timeout=5m

bootstrap-sandbox: bootstrap-namespace bootstrap-token ## Deploy Flux Operator on the sandbox Kubernetes cluster.
	# Check if running in CI
	@test $${CI?Not running in CI}

	helm install flux-operator oci://ghcr.io/controlplaneio-fluxcd/charts/flux-operator \
	  --namespace flux-system \
	  -f clusters/sandbox/flux-system/flux-operator-values.yaml \
	  --wait

	kubectl apply -f clusters/sandbox/flux-system/flux-instance.yaml

	kubectl -n flux-system wait fluxinstance/flux --for=condition=Ready --timeout=5m

bootstrap-production: ## Deploy Flux Operator on the production Kubernetes cluster.
	@test $${GITHUB_TOKEN?Environment variable not set}

	helm install flux-operator oci://ghcr.io/controlplaneio-fluxcd/charts/flux-operator \
	  --namespace flux-system \
	  --create-namespace \
	  -f clusters/prod-eu/flux-system/flux-operator-values.yaml \
	  --wait

	kubectl -n flux-system create secret docker-registry ghcr-auth \
	  --docker-server=ghcr.io \
	  --docker-username=flux \
	  --docker-password=$$GITHUB_TOKEN

	kubectl apply -f clusters/prod-eu/flux-system/flux-instance.yaml

	kubectl -n flux-system wait fluxinstance/flux --for=condition=Ready --timeout=5m
