REGION     ?= us-east-1
TF_DIR     ?= terraform/envs/lab
LOCK_TABLE ?= shopops-tflock
CLUSTER    ?= eks-shopops
ADMIN_CIDR ?= $(shell curl -s https://checkip.amazonaws.com)/32
export TF_VAR_admin_cidr ?= $(ADMIN_CIDR)

.PHONY: bootstrap init up down

bootstrap: ## One-time per account: create S3 state bucket and DynamoDB lock table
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

down: ## Ordered cleanup + CLI verification (safe to re-run)
	./scripts/cleanup.sh
