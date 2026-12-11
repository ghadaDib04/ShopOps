# Rolling Update & Rollback Demonstration (`S7-M03` / `#30`)

## Context & Cluster Constraints
- **Target:** `deployment/ui` in namespace `retail` (exposed via LoadBalancer service `ui`).
- **Startup & Probes:** Spring Boot `ui` takes ~90–110s to start; `startupProbe` (`periodSeconds: 10`, `failureThreshold: 30`) prevents premature restarts during startup.
- **Node Capacity:** Two `t3.medium` nodes host `retail` alongside Prometheus/Grafana, supporting up to 3 `ui` pods concurrently (2 baseline + 1 surge during a rolling update).

## Step 1 — Good Update (Rolling Update & Zero Downtime)
- **Visible change in `src/ui`:** `disable-demo-warnings: true` in `src/ui/src/main/resources/application.yml`.
- **Commands:**
  - Pod watch: `kubectl get pods -n retail -l app.kubernetes.io/name=ui -w`
  - Traffic loop: `while true; do printf "%s -> HTTP %s\n" "$(date +%T)" "$(curl -s -o /dev/null -w '%{http_code}' "$URL/")"; sleep 1; done`
- **Pod overlap & HTTP status:** `<to fill during live AWS run>`
- **Rollout duration:** `<to fill during live AWS run>`
- **Screenshot:** `docs/evidence/s7-m03-good-update.png`

## Step 2 — Bad Update (Failed / Stalled Rollout)
- **Trigger:** Deploy a non-existent image tag or a failing readiness check on `deployment/ui` in `retail` (and/or trigger a failing deploy in the pipeline).
- **Observed behavior:** `kubectl rollout status deployment/ui -n retail` fails/stalls while existing healthy pods continue serving `HTTP 200`.
- **Screenshot:** `docs/evidence/s7-m03-bad-update.png`

## Step 3 — Rollback & History
- **Commands & timings:**
  - `time kubectl rollout undo deployment/ui -n retail` -> `<to fill>`
  - `kubectl rollout status deployment/ui -n retail` -> `<to fill>`
  - `kubectl rollout history deployment/ui -n retail` -> `<to fill>`
- **Screenshot:** `docs/evidence/s7-m03-rollback.png`
