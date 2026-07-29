# ShopScale Autoscaling Configuration Guide

This guide explains the HPA and VPA settings used in the ShopScale demo, what each field does, and how they work together on OpenShift.

## Horizontal Pod Autoscaler (HPA)

HPA automatically adjusts the number of pod replicas based on observed metrics like CPU or memory utilization.

### Services Using HPA

| Service | Metric | Target | Min Replicas | Max Replicas |
|---------|--------|--------|--------------|--------------|
| web-frontend-v1 | CPU utilization | 50% | 1 | 5 |
| product-catalog | CPU utilization | 50% | 1 | 8 |
| order-service | Memory utilization | 60% | 1 | 5 |

### HPA YAML Fields Explained

```yaml
apiVersion: autoscaling/v2
kind: HorizontalPodAutoscaler
metadata:
  name: web-frontend-v1
spec:
  scaleTargetRef:        # Which Deployment/StatefulSet to scale
    apiVersion: apps/v1
    kind: Deployment
    name: web-frontend-v1

  minReplicas: 1         # Floor — HPA will never scale below this
  maxReplicas: 5         # Ceiling — HPA will never scale above this

  metrics:               # What metric(s) drive scaling decisions
  - type: Resource       # Built-in resource metric (cpu or memory)
    resource:
      name: cpu
      target:
        type: Utilization
        averageUtilization: 50  # Target average across all pods (%)

  behavior:              # Fine-tune how fast scaling happens
    scaleUp:
      stabilizationWindowSeconds: 30  # Wait 30s before acting on a scale-up signal
      policies:
      - type: Pods
        value: 2              # Add at most 2 pods per evaluation
        periodSeconds: 30     # Per 30-second window
    scaleDown:
      stabilizationWindowSeconds: 60  # Wait 60s before scaling down (avoids flapping)
```

#### Key Fields

- **`scaleTargetRef`** — Points to the Deployment the HPA controls. The HPA adjusts the `replicas` field on this Deployment.
- **`minReplicas` / `maxReplicas`** — Bounds for scaling. Setting both to `1` effectively disables the HPA (used in the `demo-start` overlay).
- **`metrics`** — One or more metrics the HPA evaluates. The HPA calculates the desired replica count as: `desiredReplicas = ceil(currentReplicas * (currentMetricValue / targetMetricValue))`.
  - **`Resource` type** — Uses metrics from the metrics-server (CPU, memory). Requires resource `requests` set on containers.
  - **`averageUtilization`** — Percentage relative to the pod's resource request. At 50% target with a 100m CPU request, the HPA aims to keep each pod around 50m.
- **`behavior`** — Controls scaling velocity and stability.
  - **`stabilizationWindowSeconds`** — After a scaling decision is made, the HPA waits this long before acting, using the most conservative recommendation during the window. Prevents rapid thrashing.
  - **`policies`** — Rate limits on scaling. `type: Pods, value: 2, periodSeconds: 30` means add/remove at most 2 pods every 30 seconds.

#### Demo Overlays

- **`demo-start`** — Patches all HPAs to `maxReplicas: 1`, preventing scale-out so you can show the "before" state.
- **`demo-full`** — Uses the base HPA values, allowing full autoscaling.

#### Analysis-Only Mode

To use HPA as a diagnostic tool without actually scaling, keep HPAs capped at `maxReplicas: 1` and run load:

```bash
./scripts/04-start-load.sh --no-scale
```

The HPAs will compute and report target utilization and desired replicas, but cannot add pods. Open `/dashboard/analysis` to observe what the HPA *would* do. This is useful for understanding workload characteristics before committing to scaling policies.

#### Resetting After a Demo

```bash
./scripts/04-reset-demo.sh
```

This recaps all HPAs to `maxReplicas: 1`, scales services to 0 then back to 1 (clearing accumulated memory), and stops the load generator. No resources are deleted.

### How HPA Evaluates Metrics

1. Every 15 seconds (default), the HPA controller queries the metrics-server.
2. It computes the average metric value across all pods in the Deployment.
3. It compares the average to the target and calculates the desired replica count.
4. It applies the behavior policies (stabilization window, rate limits) before acting.
5. It patches the Deployment's `replicas` field.

---

## Vertical Pod Autoscaler (VPA)

VPA automatically adjusts CPU and memory **requests and limits** on individual pods. Instead of adding more pods, it right-sizes existing ones.

### Services Using VPA

| Service | Update Mode (base) | Update Mode (demo-full) | CPU Range | Memory Range |
|---------|-------------------|------------------------|-----------|--------------|
| cart-service | Off | Auto | 10m - 1 core | 32Mi - 512Mi |

### VPA YAML Fields Explained

```yaml
apiVersion: autoscaling.k8s.io/v1
kind: VerticalPodAutoscaler
metadata:
  name: cart-service
spec:
  targetRef:              # Which Deployment to right-size
    apiVersion: apps/v1
    kind: Deployment
    name: cart-service

  updatePolicy:
    updateMode: "Off"     # Off = recommend only; Auto = apply changes
    minReplicas: 1        # Allow eviction even with a single replica

  resourcePolicy:
    containerPolicies:
    - containerName: cart-service
      minAllowed:         # VPA will never recommend below these values
        cpu: 10m
        memory: 32Mi
      maxAllowed:         # VPA will never recommend above these values
        cpu: 1
        memory: 512Mi
```

#### Key Fields

- **`targetRef`** — The Deployment whose pods the VPA manages.
- **`updateMode`** — Controls what the VPA does with its recommendations:
  - `"Off"` — Only generates recommendations (visible in VPA status). Does not modify pods.
  - `"Initial"` — Applies recommendations only when pods are first created.
  - `"Auto"` — Evicts running pods and recreates them with updated resource requests/limits.
- **`minReplicas`** — Minimum number of replicas that must exist before the VPA updater will evict a pod. Default is `2`, which means single-replica Deployments won't be updated. Set to `1` to allow eviction of the only pod.
- **`containerPolicies`** — Per-container bounds for recommendations:
  - **`minAllowed`** — Floor for recommendations. Prevents the VPA from setting requests too low.
  - **`maxAllowed`** — Ceiling for recommendations. Prevents runaway resource allocation.

#### How VPA Works

The VPA has three components:

1. **Recommender** — Watches pod resource usage over time, computes target requests using a decaying histogram of usage data.
2. **Updater** — Evicts pods whose current requests differ significantly from the recommendation. Only acts when `updateMode: Auto`.
3. **Admission Controller** — Intercepts pod creation and mutates resource requests/limits to match the VPA recommendation.

#### Demo Overlays

- **`demo-start`** — Patches VPA to `updateMode: "Off"` so you can show recommendations without applying them.
- **`demo-full`** — Patches VPA to `updateMode: "Auto"` so the VPA actively right-sizes pods.

---

## HPA vs VPA: When to Use Which

| Aspect | HPA | VPA |
|--------|-----|-----|
| Scales by | Adding/removing pods | Resizing existing pods |
| Best for | Stateless, horizontally scalable workloads | Single-instance or stateful workloads |
| Metric source | metrics-server, custom metrics | Historical usage data |
| Disruption | None (adds new pods) | Restarts pods to apply new sizes |
| Can combine? | Yes, but not on the same metric | Yes, but use VPA for memory, HPA for CPU |

In this demo, **web-frontend** and **product-catalog** use HPA (horizontal scaling for stateless web services), while **cart-service** uses VPA (right-sizing a service whose initial requests may be wrong).

---

## Payment Gateway VM (No Autoscaler)

The payment-gateway runs as a KubeVirt VirtualMachine with fixed resources (1 CPU, 1Gi memory). It does not use HPA or VPA. Instead, it demonstrates three OpenShift Virtualization capabilities:

| Scenario | Script | What It Shows |
|----------|--------|---------------|
| Distributed Tracing | `06a-vm-tracing.sh` | Traces flow from containers into the VM via OpenTelemetry. The `process_payment_legacy` span runs inside the VM. |
| Simulated Failure | `06b-vm-failure.sh` | Stopping the VM triggers a `PaymentGatewayDown` alert. Order-service gracefully degrades to mock payments. |
| Live Migration | `06c-vm-migration.sh` | VM migrates to another node with zero downtime — no dropped requests during migration. |

As load increases, **order-service** (which calls payment-gateway) scales out via HPA, spreading payment requests across more replicas. The VM itself remains static.

---

## Logging with LokiStack

The demo uses LokiStack for log aggregation, deployed in the `openshift-logging` namespace with MinIO as the S3 backend.

### Setup

```bash
# Operators are installed by 00-install-operators.sh (Loki Operator + OpenShift Logging)
# Logging stack is deployed separately:
./scripts/00-setup-logging.sh
```

This script creates:
- **LokiStack** (`logging-loki`) — `1x.extra-small` size with Ceph RBD storage
- **ClusterLogForwarder** (`collector`) — Routes application logs to the LokiStack
- **Collector ServiceAccount + RBAC** — Grants the collector permission to write logs (loki.grafana.com API group)
- **Logging UIPlugin** — Enables the Logs tab in the OpenShift Console

### Viewing Logs

In the OpenShift Console: **Observe > Logs**

Filter ShopScale logs:
```
{ kubernetes_namespace_name="shopscale" }
```

Filter by service:
```
{ kubernetes_namespace_name="shopscale", kubernetes_container_name="order-service" }
```

Filter errors:
```
{ kubernetes_namespace_name="shopscale" } |= "ERROR"
```

---

## OpenShift Documentation

- [Horizontal Pod Autoscaler (HPA)](https://docs.redhat.com/en/documentation/openshift_container_platform/4.17/html/nodes/nodes-pods-autoscaling)
- [Vertical Pod Autoscaler (VPA)](https://docs.redhat.com/en/documentation/openshift_container_platform/4.17/html/nodes/nodes-pods-vertical-autoscaler)
- [HPA Scaling Behavior](https://docs.redhat.com/en/documentation/openshift_container_platform/4.17/html/nodes/nodes-pods-autoscaling#nodes-pods-autoscaling-policies_nodes-pods-autoscaling)
- [Managing Metrics](https://docs.redhat.com/en/documentation/openshift_container_platform/4.17/html/monitoring/managing-metrics)
- [OpenShift Virtualization](https://docs.redhat.com/en/documentation/openshift_container_platform/4.17/html/virtualization/index)
- [Live Migration](https://docs.redhat.com/en/documentation/openshift_container_platform/4.17/html/virtualization/live-migration)
- [Distributed Tracing](https://docs.redhat.com/en/documentation/openshift_container_platform/4.17/html/distributed_tracing/index)
- [OpenShift Logging](https://docs.redhat.com/en/documentation/openshift_container_platform/4.17/html/logging/index)
- [LokiStack Configuration](https://docs.redhat.com/en/documentation/openshift_container_platform/4.17/html/logging/logging-6-2#log-storage-cr-lokistack)
