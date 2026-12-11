#!/usr/bin/env bash
set -euo pipefail

TF_DIR="${TF_DIR:-terraform/envs/lab}"
REGION="${AWS_REGION:-us-east-1}"
REPO="${GITHUB_REPO:-$(gh repo view --json nameWithOwner -q .nameWithOwner 2>/dev/null || echo "ghadaDib04/ShopOps")}"
JENKINS_IP="${1:-$(terraform -chdir="${TF_DIR}" output -raw jenkins_public_ip)}"

if [[ -z "${JENKINS_IP}" ]]; then
  echo "Error: could not resolve jenkins_public_ip from ${TF_DIR}" >&2
  exit 1
fi

if [[ -z "${GH_TOKEN:-}" ]]; then
  SSM_TOKEN=$(aws ssm get-parameter --name /shopops/github-token --with-decryption --query Parameter.Value --output text --region "${REGION}" 2>/dev/null || true)
  if [[ -n "${SSM_TOKEN}" && "${SSM_TOKEN}" != "None" ]]; then
    export GH_TOKEN="${SSM_TOKEN}"
  fi
fi

WEBHOOK_URL="http://${JENKINS_IP}:8080/github-webhook/"

HOOK_ID=$(gh api "repos/${REPO}/hooks" --jq '.[] | select(.config.url | endswith("/github-webhook/")) | .id' | head -n 1)

if [[ -n "${HOOK_ID}" ]]; then
  gh api --method PATCH "repos/${REPO}/hooks/${HOOK_ID}" \
    -F active=true \
    -f "events[]=push" \
    -f "config[url]=${WEBHOOK_URL}" \
    -f "config[content_type]=json" \
    -f "config[insecure_ssl]=0" >/dev/null
  echo "Updated GitHub webhook (id=${HOOK_ID}) for ${REPO} -> ${WEBHOOK_URL}"
else
  gh api --method POST "repos/${REPO}/hooks" \
    -f name=web \
    -F active=true \
    -f "events[]=push" \
    -f "config[url]=${WEBHOOK_URL}" \
    -f "config[content_type]=json" \
    -f "config[insecure_ssl]=0" >/dev/null
  echo "Created GitHub webhook for ${REPO} -> ${WEBHOOK_URL}"
fi
