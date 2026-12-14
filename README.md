# ShopOps — Cloud-Native Retail Store on Amazon EKS

End-to-end DevOps, Cloud Infrastructure, and Site Reliability Engineering (SRE) implementation of the AWS Containers Retail Store application on Amazon EKS (`us-east-1`). Built with Terraform Infrastructure-as-Code, Kustomize Kubernetes manifests, Jenkins CI/CD, Prometheus/Grafana observability, Horizontal Pod Autoscaling (HPA), `k6` load testing, and automated FinOps teardown[cite: 1, 2].

---

## 1. Project Goal

Deliver a reproducible, production-patterned microservices platform on AWS Learner Lab infrastructure that demonstrates:
- **Automated Infrastructure Provisioning & Teardown:** One-command cluster creation (`make up`) and zero-leftover FinOps cleanup (`make down`) using Terraform with remote S3 + DynamoDB state locking[cite: 1, 2].
- **Safe Delivery & Rollbacks:** Automated container builds and zero-downtime rolling deployments with verified rollback recovery[cite: 2].
- **Full-Stack Observability & Resilience:** Real-time metrics, custom Prometheus alerting rules, HPA autoscaling under `k6` load, JVM probe hardening, and blameless incident analysis[cite: 2].

---

## 2. Architecture Diagram

```text
                        ┌─────────────────────────────────────────┐
                        │           Developer / Git Repo          │
                        └────────────────────┬────────────────────┘
                                             │ git push
                                             ▼
┌───────────────────┐   builds/pushes   ┌─────────┐   deploys    ┌────────────────────────────────────────┐
│   Amazon ECR      │◄──────────────────┤ Jenkins │─────────────►│           Amazon EKS (eks-shopops)     │
│ (5 service repos) │                   │  (EC2)  │              │         2 × t3.medium Worker Nodes     │
└─────────┬─────────┘                   └─────────┘              │                                        │
          │ pulls images                                         │  ┌──────────────────────────────────┐  │
          └─────────────────────────────────────────────────────►│  │        Namespace: retail          │  │
                                                                 │  │                                  │  │
  Users ──► AWS LoadBalancer ───────────────────────────────────►│  │  ui (HPA 2–5 pods, startupProbe) │  │
                                                                 │  │   ├──► catalog  ──► MySQL (EBS)  │  │
                                                                 │  │   ├──► cart     ──► DynamoDB     │  │
                                                                 │  │   ├──► orders   ──► Postgres/MQ  │  │
                                                                 │  │   └──► checkout ──► Redis        │  │
                                                                 │  └──────────────────────────────────┘  │
                                                                 │                                        │
                                                                 │  ┌──────────────────────────────────┐  │
                                                                 │  │      Namespace: monitoring       │  │
                                                                 │  │  Prometheus + Grafana + Alerts   │  │
                                                                 │  └──────────────────────────────────┘  │
                                                                 └────────────────────────────────────────┘
```

### Microservices Overview

| Service | Language | Persistence / Dependencies | Role |
| :--- | :--- | :--- | :--- |
| [`ui`](./src/ui/) | Java (Spring Boot) | Connects to downstream APIs | Storefront web UI & topology viewer (public LoadBalancer)[cite: 2] |
| [`catalog`](./src/catalog/) | Go | MySQL (`catalog-mysql`) | Product catalog & inventory API[cite: 2] |
| [`cart`](./src/cart/) | Java | Amazon DynamoDB | User shopping cart API[cite: 2] |
| [`orders`](./src/orders/) | Java | PostgreSQL + RabbitMQ | Order creation & async messaging[cite: 2] |
| [`checkout`](./src/checkout/) | Node.js | Redis (`checkout-redis`) | Checkout orchestration API[cite: 2] |

---

## 3. Prerequisites

Install and configure the following tools locally before running the quickstart:

- **AWS CLI v2** configured with active AWS Learner Lab credentials (`~/.aws/credentials`)[cite: 2]
- **Terraform** (`>= 1.5`)
- **kubectl** & **Helm** (`>= 3.12`)
- **Docker** (for building container images and running `k6` load tests)
- **curl** & **jq**

---

## 4. Quick Start (`make bootstrap` / `make up` / `make down`)

### Step 1 — One-Time Account Bootstrap (New AWS Account Only)
Creates the remote Terraform state S3 bucket (`shopops-tfstate-<ACCOUNT_ID>`) and DynamoDB lock table (`shopops-tflock`):

```bash
make bootstrap
```

### Step 2 — Provision Infrastructure (`make up`)
Refresh `~/.aws/credentials` from your AWS Learner Lab session, then run `make up` to provision the VPC, EKS cluster (`eks-shopops`), ECR repositories, DynamoDB tables, Jenkins EC2 host, `kubeconfig`, and EBS `StorageClass`:

```bash
export TF_VAR_admin_cidr="$(curl -s ifconfig.me)/32"
make up
```

### Step 3 — Deploy the Retail Application (`make app`)
*(If rebuilding in an empty account, ensure service images are pushed to your ECR repositories first via Jenkins or local Docker build/push.)*

```bash
make app
kubectl get pods -n retail
```

Retrieve the live Storefront URL:

```bash
export URL="http://$(kubectl get svc ui -n retail -o jsonpath='{.status.loadBalancer.ingress[0].hostname}')"
echo "Storefront URL: $URL"
```

### Step 4 — Deploy Monitoring & Alerting (`make monitoring`)

```bash
read -rsp "Grafana admin password: " GRAFANA_PASSWORD; echo
export GRAFANA_PASSWORD
make monitoring
```

### Step 5 — End-of-Session Teardown (`make down`)

```bash
make down
```

---

## 5. CI/CD Usage (Jenkins)

> *Teammate B — please verify/expand this section once S7-M03 merges.*

- **Jenkins Server:** Provisioned via Terraform (`terraform/envs/lab`, `module "jenkins"`), restricted to `var.admin_cidr` (`/32` public IP).
- **Pipeline Workflow:**
  1. Pushing changes under `src/` triggers the Jenkins pipeline (`Jenkinsfile`), which builds updated Docker images, pushes them to Amazon ECR, and rolls out updates to the `retail` namespace (`kubectl rollout status deployment/ui -n retail`).
  2. **Rollback Protection:** If a faulty image tag or failing readiness probe is deployed, `kubectl rollout status` fails the pipeline while existing healthy pods continue serving traffic.
  3. **Manual Rollback:**
     ```bash
     kubectl rollout undo deployment/ui -n retail
     kubectl rollout history deployment/ui -n retail
     ```
- Full rolling update & rollback walkthrough: [`docs/rollback_demo.md`](./docs/rollback_demo.md).

---

## 6. Monitoring & Dashboards Access

Observability is powered by `prometheus-community/kube-prometheus-stack` (`v94.6.0`) in the `monitoring` namespace (`helm-values/kube-prometheus-stack.yaml`) along with custom Prometheus alerting rules (`CrashLoopBackOff` / pod restart alerts)[cite: 2].

Open local port-forwards in separate terminals:

```bash
# Grafana UI -> http://localhost:3000 (user: admin, password: $GRAFANA_PASSWORD)
kubectl port-forward -n monitoring svc/monitoring-grafana 3000:80

# Prometheus UI -> http://localhost:9090
kubectl port-forward -n monitoring svc/monitoring-kube-prometheus-prometheus 9090:9090
```

- **Key Grafana Dashboard:** `Kubernetes / Compute Resources / Workload` → select `namespace: retail` and `workload: ui` to inspect live CPU, memory, and network usage across scaled pods.

---

## 7. Repository Layout

```text
ShopOps/
├── Makefile                        # Automation targets: bootstrap, init, up, app, monitoring, down[cite: 1]
├── README.md                       # Project documentation & quickstart guide
├── terraform/
│   └── envs/lab/                   # Terraform root module (VPC, EKS, ECR, DynamoDB, Jenkins)[cite: 1]
├── k8s/
│   ├── kustomization.yaml          # Kustomize entrypoint for retail namespace & patches
│   ├── storage/                    # EBS StorageClass manifest[cite: 1]
│   ├── patches/
│   │   └── ui-probes.yaml          # startupProbe + 5s timeout hardening for Spring Boot UI
│   └── monitoring/                 # Custom PrometheusRule alert definitions
├── helm-values/
│   └── kube-prometheus-stack.yaml  # Right-sized values for Prometheus, Grafana & Alertmanager[cite: 2]
├── scripts/
│   ├── bootstrap_state.sh          # Creates S3 tfstate bucket & DynamoDB lock table[cite: 1]
│   ├── cleanup.sh                  # Ordered AWS/K8s teardown + CLI verification[cite: 1]
│   └── loadtest.js                 # Staged k6 load test (up to 80 VUs over 8m)
├── src/                            # Application microservices (ui, catalog, cart, orders, checkout)[cite: 2]
└── docs/
    ├── postmortem.md               # Blameless post-mortem (S7-M04)
    ├── rollback_demo.md            # Rolling update & rollback validation (S7-M03)
    ├── implementation/             # Sprint plans and milestone specifications
    └── evidence/                   # Load test logs, HPA outputs, Grafana screenshots & cleanup proofs
```

---

## 8. FinOps Rules (AWS Learner Lab Credit Protection)

AWS Learner Lab accounts operate on a strict fixed credit cap. Every team member must follow these rules:

1. **Always run `make down` at least 15 minutes before your 4-hour lab session expires.**
2. **Never run `terraform destroy` directly** without `make down` (`scripts/cleanup.sh`), because Kubernetes `LoadBalancer` services and EBS `PersistentVolumeClaims` must be deleted first or they will orphan AWS resources and block VPC deletion[cite: 2].
3. **Verify zero billable leftovers:** Confirm that `make down` prints `OK` for EKS clusters, EC2 instances, ELB/ELBv2 load balancers, NAT gateways, EBS volumes, ECR repositories, and application DynamoDB tables.
4. **Intentional exceptions:** Only `shopops-tfstate-<ACCOUNT_ID>` (S3) and `shopops-tflock` (DynamoDB) remain between sessions (costing cents) and should only be deleted at the very end of the course.

---

## 9. Known Limitations & Mitigations

| Limitation / Risk | Impact | Mitigation |
| :--- | :--- | :--- |
| **2-Node Capacity Ceiling (`2 × t3.medium`)** | Hosting both `retail` microservices and `kube-prometheus-stack` leaves allocatable CPU/RAM for at most **3 concurrent `ui` pods**; HPA replicas 4–5 remain `Pending` at peak load. | Keeps AWS credit burn low while proving HPA scale-out (`2 → 5`) and safe rolling updates (`maxSurge: 1`). |
| **Slow Spring Boot Cold-Start (~90–110s under load)** | Default Kubernetes liveness probes killed initializing pods under CPU contention during load testing. | Resolved via `startupProbe` (`30 × 10s` window) and `5s` probe timeouts in `k8s/patches/ui-probes.yaml`. |
| **AWS Learner Lab 4-Hour Session Limit** | IAM session tokens expire every 4 hours and stop active EC2 nodes if not torn down cleanly. | Enforce `make down` before timer expiry and refresh `~/.aws/credentials` at session start[cite: 2]. |
| **Ephemeral ECR Images Across Teardowns** | `make down` deletes ECR repositories to avoid storage charges, requiring images to be rebuilt/pushed after a fresh `make up`. | Automated via the Jenkins pipeline build stage. |

---

## 10. Evidence, Dashboards & Post-Mortem Links

- **Blameless Incident Post-Mortem (`S7-M04`):** [`docs/postmortem.md`](./docs/postmortem.md)
- **Rolling Update & Rollback Demo (`S7-M03`):** [`docs/rollback_demo.md`](./docs/rollback_demo.md)
- **Load Testing & HPA Autoscaling Evidence (`S7-M02`):**
  - Baseline & Verification `k6` Logs: [`docs/evidence/s7-m02-loadtest.txt`](./docs/evidence/s7-m02-loadtest.txt), [`docs/evidence/s7-m02-loadtest-run2.txt`](./docs/evidence/s7-m02-loadtest-run2.txt)
  - HPA Scale-Out Logs: [`docs/evidence/s7-m02-hpa.txt`](./docs/evidence/s7-m02-hpa.txt), [`docs/evidence/s7-m02-hpa-run2.txt`](./docs/evidence/s7-m02-hpa-run2.txt)
  - Pod & Grafana CPU Screenshots: [`docs/evidence/s7-m02-replicas.png`](./docs/evidence/s7-m02-replicas.png), [`docs/evidence/s7-m02-grafana-cpu.png`](./docs/evidence/s7-m02-grafana-cpu.png)
- **CLI-Verified FinOps Cleanup (`S7-M05`):** [`docs/evidence/cleanup-ghada.txt`](./docs/evidence/cleanup-ghada.txt)

---

## 11. Team

| Member | Primary Layers Owned |
| :--- | :--- |
| **Ghada** | Observability (`kube-prometheus-stack`, Grafana, alerts), HPA & `k6` load testing, `ui` probe hardening, blameless post-mortem, FinOps cleanup verification, README & Makefile , Terraform AWS infrastructure (`VPC`, `EKS`, `ECR`, `DynamoDB`), Kubernetes base manifests & storage |
| **Sara** | Jenkins CI/CD pipeline, rolling update & rollback demo (`S7-M03`), service container builds |
