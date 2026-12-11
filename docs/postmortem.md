# Incident Post-Mortem: Storefront (`ui`) Pod Restart Loops and HTTP Errors Under Load

* **Date:** December 11, 2026
* **Duration:** ~8 minutes (during S7-M02 baseline `k6` load test)
* **Severity:** SEV-2 (Partial service degradation; 4.96% request failure rate and elevated latency)
* **Author:** Team Member C
* **Status:** Resolved & Verified

---

## Summary

During the baseline `k6` load test (`S7-M02`, ramping up to 80 virtual users), the `ui` storefront service experienced repeated container restarts (`Exit Code 137 / 143`), resulting in **846 failed HTTP requests (4.96% error rate)** and a **`p(95)` latency of 1.91s** (with max spikes up to `60s`). The incident was caused by an overly aggressive Kubernetes `livenessProbe` (`initialDelaySeconds: 60`, `timeoutSeconds: 1`, `failureThreshold: 3`) terminating Spring Boot `ui` pods before initialization completed under CPU contention, alongside cluster capacity limits capping active `ui` pods at 3 across two `t3.medium` nodes. Adding a `startupProbe` (5-minute startup window) and increasing probe timeouts to `5s` completely eliminated restarts (`0` restarts) and reduced failed requests to **`0.00%`** in the verification load test.

## Impact

* **User/Traffic Impact:** Out of 17,056 total HTTP requests (`GET /` and `GET /actuator/health`), 846 requests (`4.96%`) failed due to dropped connections and timeouts during pod terminations.
* **Latency Degradation:** `p(95)` response time degraded to `1.91s` (compared to `550.98ms` healthy baseline under identical load), with maximum request durations hitting `60s`.
* **Autoscaling Capacity Impact:** While the HPA scaled `Deployment/ui` from `2` to `5` replicas, 2 replicas remained `Pending` due to insufficient allocatable CPU/memory on the two `t3.medium` nodes.

## Timeline (CET)

* **16:59** — Baseline `k6` load test (`8m` staged ramp to 80 VUs) started against `Deployment/ui` (`2` active replicas).
* **17:01** — CPU utilization crossed the `50%` HPA target; HPA scaled `Deployment/ui` to `3` and subsequently `5` replicas.
* **17:02** — Two newly scheduled `ui` pods entered `Pending` state due to node resource exhaustion (`Insufficient cpu` / `Insufficient memory`).
* **17:03** — Under CPU contention, Spring Boot startup time on `ui` pods stretched to ~90–110 seconds. The `livenessProbe` began failing after 60s (`HTTP probe failed with statuscode: 500` / client timeout at `1s`).
* **17:04–17:06** — Kubelet terminated and restarted `ui` pods (`2` to `4` restarts per pod), dropping in-flight connections and driving `http_req_failed` to `4.96%`.
* **17:07** — `k6` load test completed; traffic dropped to `0%`, and HPA scaled `Deployment/ui` back down to `2` replicas after the stabilization window.
* **17:15** — Root cause confirmed via `kubectl describe pod`, container logs (`Started UiApplication in 86.6s (process running for 109.689)`), and pod events.
* **17:25** — Fix applied in `k8s/patches/ui-probes.yaml` (`startupProbe` with `30 × 10s` window and `5s` probe timeouts).
* **17:30–17:38** — Verification `k6` load test (Run 2) completed with **`0` pod restarts**, **`0.00%` failed requests** across 36,486 requests, and `p(95)` latency of **`550.98ms`**.

## Root Cause Analysis

1. **Missing `startupProbe` for JVM/Spring Boot Initialization:** The `ui` container relies on a JVM/Spring Boot runtime that requires ~90–110 seconds to initialize when sharing CPU on `t3.medium` instances under load. Without a `startupProbe`, the `livenessProbe` began checking `/actuator/health/liveness` at 60 seconds and killed healthy, still-booting containers after three `1s` timeouts.
2. **Tight `1s` Probe Timeout Under CPU Contention:** During peak load (80 VUs), brief garbage collection or CPU scheduling delays caused `livenessProbe` and `readinessProbe` checks to exceed `1s`, triggering false-positive failures and cascading restarts.
3. **Node Resource Ceiling (`2 × t3.medium`):** Hosting both the `retail` application microservices and the `kube-prometheus-stack` monitoring suite on two `t3.medium` nodes left enough allocatable capacity for at most 3 concurrent `ui` pods (`200m` CPU / `512Mi` memory each), leaving replicas 4 and 5 `Pending`.

## What Went Well & What Went Badly

* **What Went Well:**
  * HPA detected the CPU surge within ~2 minutes and scaled `Deployment/ui` from `2` to `5` replicas as configured.
  * Prometheus/Grafana dashboards and `kubectl` diagnostics made it straightforward to correlate latency spikes directly with container restart events (`Exit Code 137 / 143`).
  * The `startupProbe` patch resolved the issue cleanly on the first verification run (`+113.9%` throughput, `0.00%` errors).
* **What Went Badly:**
  * Default probe settings (`initialDelaySeconds: 60`, `timeoutSeconds: 1`) were not calibrated for Spring Boot startup times under heavy CPU load.
  * HPA `maxReplicas: 5` exceeded the physical allocatable capacity of the 2-node cluster, resulting in `Pending` pods during peak traffic.

## Action Items

| Action Item | Owner | Priority | Status |
| :--- | :--- | :--- | :--- |
| Add `startupProbe` (`periodSeconds: 10`, `failureThreshold: 30`) and increase `livenessProbe`/`readinessProbe` timeouts to `5s` in `k8s/patches/ui-probes.yaml`. | Member C | P0 | **Done** (`S7-M02`) |
| Align HPA `maxReplicas` with node pool capacity (or enable Cluster Autoscaler / increase node count) so scaled pods do not stall in `Pending`. | Member A | P1 | Planned (`S8`) |
| Add a Prometheus alert rule for `kube_pod_container_status_restarts_total` and `kube_pod_status_phase{phase="Pending"}` > 5m to catch probe loops and scheduling ceilings early. | Member B | P2 | Planned (`S8`) |
