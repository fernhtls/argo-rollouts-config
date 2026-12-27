.PHONY: help lint set-image deploy clean install uninstall
.DEFAULT_GOAL := help

CONTEXT := $(shell kubectl config current-context)
# no need as the whole kustomize creates and drops the namespace as well
# NAMESPACE := $(shell kubectl config view -o jsonpath='{.contexts}' | jq -r '.[] | select(.name == "$(CONTEXT)") | .context.namespace')
# sets IMAGE with default only if env var does  not exist
IMAGE ?= localhost/app-argo-rollouts:v1.0.0

help:
	@printf '  %-20s  %s\n' 'COMMAND' 'DESCRIPTION'
	@printf '  %-20s  %-100s\n' '--------------------' '---------------------------------------------------------------------------------------------------'
	@awk 'BEGIN {FS = ":.*##"} /^[a-zA-Z0-9_-]+:.*##/ {printf "  %-20s %-100s\n", $$1, $$2}' $(MAKEFILE_LIST)

lint-app: ## Linter for the go app
	@echo "Checking mismatch patterns with vet ..."
	@cd ./app && goenv use -q && go vet .
	@echo "vet checks done!"
	@echo " --- "
	@echo "Running golangci-lint ..."
	@cd ./app && goenv use -q && golangci-lint run .
	@echo "golanci-lint done!"

lint-k8s: ## Linter with kubeconform for the templates from kustomize
	@echo "Running kubeconform check ..."
	@kustomize build --load-restrictor LoadRestrictionsNone ./k8s-deployments/overlays/canary | kubeconform \
		-schema-location default \
		-schema-location 'https://raw.githubusercontent.com/datreeio/CRDs-catalog/main/{{.Group}}/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json' \
		-strict -summary
	@echo "kubeconform done!"

lint: lint-app lint-k8s ## Linter the go app and the kustomize configuration

set-image-canary: ## Set an image on the canary kustomize config (set IMAGE env var and run make to set a new image)
	@echo "Setting canary image ${IMAGE} ..."
	@cd ./k8s-deployments/overlays/canary && \
		kustomize edit set image app-argo-rollouts=${IMAGE}
	@echo "Image set on kustomize config!"

set-image-bluegreen: ## Set an image on the blue-green kustomize config (set IMAGE env var and run make to set a new image)
	@echo "Setting blue-green image ${IMAGE} ..."
	@cd ./k8s-deployments/overlays/blue-green && \
		kustomize edit set image app-argo-rollouts=${IMAGE}
	@echo "Image set on kustomize config!"

set-image: set-image-canary set-image-bluegreen ## Sets the image to both kustomize configs

install-argorollouts: ## Installs the CRDs for argo-rollouts on your cluster
	@kubectl get namespace argo-rollouts || kubectl create namespace argo-rollouts
	@kubectl apply --server-side --force-conflicts -n argo-rollouts -f https://github.com/argoproj/argo-rollouts/releases/latest/download/install.yaml
	@echo "ArgoRollouts installed!"
	@echo "############### --- ###############"

install-prometheus: ## Installs the prometheus stack
	@kubectl get namespace prometheus || kubectl create namaspace prometheus
	@helm repo add prometheus-community https://prometheus-community.github.io/helm-charts
	@helm -n prometheus status prometheus || helm -n prometheus install prometheus prometheus-community/prometheus
	@echo "Promtheus  installed!"
	@echo "############### --- ###############"

install: install-argorollouts install-prometheus ## Install Argorollouts and prometheus

uninstall: ## uninstall ArgoRollouts and Prometheus
	@kubectl get namespace argo-rollouts && kubectl delete namespace argo-rollouts --force
	@echo "--> Ps: this is not removing the server-side objects from argo-rollouts, only the controller in the namespace."
	@echo "############### --- ###############"
	@helm -n prometheus status prometheus > /dev/null && helm -n prometheus uninstall prometheus

deploy-canary: ## Deploys the current kustomize config to the current k8s context set
	@echo "Deploying canary resources on context / cluster '${CONTEXT}' ..."
	@kustomize build --load-restrictor LoadRestrictionsNone ./k8s-deployments/overlays/canary | kubectl apply -f -
	
deploy-bluegreen: ## Deploys the current kustomize config to the current k8s context set
	@echo "Deploying blue-green resources on context / cluster '${CONTEXT}' ..."
	@kustomize build --load-restrictor LoadRestrictionsNone ./k8s-deployments/overlays/blue-green | kubectl apply -f -

deploy: deploy-canary deploy-bluegreen ## Deploys all canary and bluegreen resources

clean-canary: ## Removes all k8s resources created on the current context
	@echo "Removing canary resources on context / cluster '${CONTEXT}' ..."
	@kustomize build --load-restrictor LoadRestrictionsNone ./k8s-deployments/overlays/canary | kubectl delete --force=true -f -

clean-bluegreen: ## Removes all k8s resources created on the current context
	@echo "Removing blue-green resources on context / cluster '${CONTEXT}' ..."
	@kustomize build --load-restrictor LoadRestrictionsNone ./k8s-deployments/overlays/blue-green | kubectl delete --force=true -f -

clean: clean-canary clean-bluegreen ## Clean all canary and blue-green resources
