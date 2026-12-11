# S7-M03 Rolling Update and Rollback Demonstration

- **Cluster / Namespace / Deployment:** `eks-shopops` (`t3.medium` x2), namespace `retail`, deployment `ui` (`RollingUpdate` with `maxSurge: 1`, `maxUnavailable: 0`).
- **Continuous Availability Check:** `curl` loop (`sleep 3`) against the `ui` LoadBalancer returned `HTTP 200` with no interruption across updates and rollback.

## Results

1. **Good Update (`:1.6.3`):** `deployment "ui" successfully rolled out` in **1.768s** real time (`kubectl rollout history` showing revisions `2` and `3`).
2. **Bad Update (`:does-not-exist`):** New pod `ui-856966b74f-lk4lp` entered **`0/1 ImagePullBackOff`** while existing pods `ui-6d6d998c8d-h55bv` and `ui-6d6d998c8d-s98lb` remained **`1/1 Running`**.
3. **Rollback (`kubectl rollout undo`):** Rolled back in **3.958s** real time (`deployment "ui" successfully rolled out`), restoring `1/1 Running` state (`kubectl rollout history` showing revisions `4` and `5`).
