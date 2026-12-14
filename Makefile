REGION     ?= us-east-1
TF_DIR     ?= terraform/envs/lab
LOCK_TABLE ?= shopops-tflock
CLUSTER    ?= eks-shopops
ADMIN_CIDR ?= $(shell curl -s https://checkip.amazonaws.com)/32
export TF_VAR_admin_cidr ?= $(ADMIN_CIDR)

# Automatically detect current public IP for Terraform var.admin_cidr if not already exported
export TF_VAR_admin_cidr ?= $(shell curl -s --max-time 5 ifconfig.me)/32

.PHONY: bootstrap init up app monitoring down

bootstrap: ## One-time per AWS account: create S3 state bucket and DynamoDB lock table
	./scripts/bootstrap_state.sh

init: ## Initialize Terraform backend dynamically for the current AWS account
	@ACCOUNT_ID=$$(aws sts get-caller-identity --query Account --output text); \
	BUCKET="shopops-tfstate-$${ACCOUNT_ID}"; \
	terraform -chdir=$(TF_DIR) init -reconfigure -input=false \
		-backend-config="bucket=$${BUCKET}" \
		-backend-config="key=lab/terraform.tfstate" \
		-backend-config="region=$(REGION)" \
		-backend-config="dynamodb_table=$(LOCK_TABLE)"

up: init ## Build everything: VPC, EKS, ECR, data, add-ons, StorageClass, Retail app, Jenkins RBAC & webhook
	@aws sts get-caller-identity >/dev/null || { echo "AWS credentials missing/expired"; exit 1; }
	terraform -chdir=$(TF_DIR) apply -auto-approve
	aws eks update-kubeconfig --name $(CLUSTER) --region $(REGION)
	kubectl wait --for=condition=Ready nodes --all --timeout=300s
	kubectl apply -f k8s/storage/
	kubectl apply -k k8s/
	@kubectl get nodes
	bash scripts/setup_jenkins_kubeconfig.sh
	bash scripts/update_webhook.sh
	@echo "Cluster, Retail app, and Jenkins ready. End every session with: make down"
	@kubectl get nodes
	@echo "Infrastructure ready. Next: deploy the retail app (kubectl apply -k k8s/) and monitoring stack."
	@echo "End every session with: make down"

app: ## Deploy the ShopOps retail microservices, HPA, and probe patches
	kubectl apply -k k8s/
	kubectl rollout status deployment/ui -n retail --timeout=300s

monitoring: ## Install kube-prometheus-stack and S6 alerting rules
	helm repo add prometheus-community https://prometheus-community.github.io/helm-charts
	helm repo update
	@test -n "$$GRAFANA_PASSWORD" || { echo "Error: export GRAFANA_PASSWORD before running 'make monitoring'"; exit 1; }
	helm upgrade --install monitoring prometheus-community/kube-prometheus-stack \
		--version 94.6.0 -n monitoring --create-namespace \
		-f helm-values/kube-prometheus-stack.yaml \
		--set grafana.adminPassword="$$GRAFANA_PASSWORD" \
		--disable-openapi-validation \
		--timeout 10m
	@if [ -d k8s/monitoring ]; then kubectl apply -f k8s/monitoring/; fi

down: ## Ordered cleanup + CLI verification (safe to re-run)
	./scripts/cleanup.sh