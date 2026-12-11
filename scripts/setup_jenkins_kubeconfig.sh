#!/usr/bin/env bash
set -euo pipefail

REGION="${AWS_REGION:-us-east-1}"
CLUSTER="${CLUSTER_NAME:-eks-shopops}"
PARAM_NAME="/shopops/jenkins-kubeconfig"

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

ENDPOINT="$(aws eks describe-cluster --name "$CLUSTER" --region "$REGION" --query 'cluster.endpoint' --output text)"
CA_DATA="$(aws eks describe-cluster --name "$CLUSTER" --region "$REGION" --query 'cluster.certificateAuthority.data' --output text)"
TOKEN="$(kubectl create token jenkins-deployer -n retail --duration=24h)"

cat > "${TMP_DIR}/kubeconfig" <<KCFG
apiVersion: v1
kind: Config
clusters:
- name: ${CLUSTER}
  cluster:
    server: ${ENDPOINT}
    certificate-authority-data: ${CA_DATA}
contexts:
- name: jenkins-deployer@${CLUSTER}
  context:
    cluster: ${CLUSTER}
    namespace: retail
    user: jenkins-deployer
current-context: jenkins-deployer@${CLUSTER}
users:
- name: jenkins-deployer
  user:
    token: ${TOKEN}
KCFG

KUBECONFIG_B64="$(base64 < "${TMP_DIR}/kubeconfig" | tr -d '\n')"

aws ssm put-parameter \
  --region "$REGION" \
  --name "$PARAM_NAME" \
  --type "SecureString" \
  --value "$KUBECONFIG_B64" \
  --overwrite >/dev/null

echo "Stored jenkins-deployer kubeconfig in SSM (${PARAM_NAME})"

INSTANCE_ID="$(aws ec2 describe-instances --region "$REGION" \
  --filters "Name=tag:Name,Values=shopops-jenkins" "Name=instance-state-name,Values=running" \
  --query 'Reservations[0].Instances[0].InstanceId' --output text)"

if [[ -n "${INSTANCE_ID}" && "${INSTANCE_ID}" != "None" ]]; then
  echo "Waiting for Jenkins EC2 instance (${INSTANCE_ID}) to be online in SSM..."
  for _ in $(seq 1 24); do
    PING="$(aws ssm describe-instance-information --region "$REGION" \
      --filters "Key=InstanceIds,Values=${INSTANCE_ID}" \
      --query 'InstanceInformationList[0].PingStatus' --output text 2>/dev/null || true)"
    [[ "$PING" == "Online" ]] && break
    sleep 5
  done

  CMD_ID="$(aws ssm send-command \
    --region "$REGION" \
    --instance-ids "${INSTANCE_ID}" \
    --document-name "AWS-RunShellScript" \
    --parameters 'commands=[
      "set -euo pipefail",
      "B64=$(aws ssm get-parameter --region us-east-1 --name /shopops/jenkins-kubeconfig --with-decryption --query Parameter.Value --output text)",
      "grep -v ^EKS_KUBECONFIG_B64= /etc/jenkins-secrets.env > /etc/jenkins-secrets.env.tmp || true",
      "printf '\''EKS_KUBECONFIG_B64=\"%s\"\\n'\'' \"$B64\" >> /etc/jenkins-secrets.env.tmp",
      "chmod 600 /etc/jenkins-secrets.env.tmp && mv /etc/jenkins-secrets.env.tmp /etc/jenkins-secrets.env",
      "systemctl restart jenkins"
    ]' \
    --query 'Command.CommandId' --output text)"

  sleep 3
  aws ssm wait command-executed --region "$REGION" --command-id "$CMD_ID" --instance-id "$INSTANCE_ID"
  echo "Updated Jenkins secret file credential (eks-kubeconfig) and restarted Jenkins."
fi
