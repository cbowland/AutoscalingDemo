# ShopScale Demo Runbook

## Pre-Demo Setup

### Cluster Configuration

For the default setup (OpenShift internal registry, `shopscale` namespace):

```bash
make setup    # prereqs → build → deploy → verify
```

For a new cluster or custom registry:

```bash
# 1. Create cluster config
make new-cluster CLUSTER=my-cluster

# 2. Edit the config
vi deploy/overlays/clusters/my-cluster/cluster.env          # namespace, registry
vi deploy/overlays/clusters/my-cluster/kustomization.yaml   # stage, image overrides

# 3. Build and deploy
make setup CLUSTER=my-cluster
```

The cluster overlay selects a **stage** (`demo-start` or `demo-full`) and can override the namespace and image registry. All scripts read from the cluster's `cluster.env` automatically.

### Verify

```bash
make verify CLUSTER=my-cluster    # Checks route accessibility and pod status
make status CLUSTER=my-cluster    # Full status overview
```

### Dry Run

Preview rendered Kustomize output without applying:

```bash
make render CLUSTER=my-cluster
```

### Configuration

Service configuration is managed through `configMapGenerator` using `.env` files:

- **`deploy/base/config/shared.env`** → `shopscale-config` ConfigMap (OTLP endpoint, service URLs)
- **`deploy/base/config/loadgen.env`** → `loadgen-config` ConfigMap (target host, user count, spawn rate)

Stage overlays can override values (e.g. `demo-full` sets 100 users). To change at runtime:

```bash
oc patch configmap shopscale-config -n shopscale --type='merge' \
  -p '{"data":{"OTEL_EXPORTER_OTLP_ENDPOINT":"http://new-tempo:4317"}}'
```

Observability resources (PrometheusRules, Tempo) are included in the Kustomize base. Logging requires a separate setup step:

```bash
./scripts/00-setup-logging.sh    # LokiStack + ClusterLogForwarder + logging UIPlugin
```

This deploys a LokiStack (`1x.extra-small`) with MinIO S3 backend and a ClusterLogForwarder that routes application and infrastructure logs. COO UIPlugins (distributed tracing, dashboards, logging) are applied by `scripts/02-deploy-base.sh`.

---

## Act 1: "The Undersized Deployment" (5 min)

**Talking Point**: Everything works at low traffic, but resource requests are guesses.

### Show

```bash
# Show all pods running
oc get pods -n shopscale

# Show the VM
oc get vm -n shopscale

# Show the route
oc get route shopscale -n shopscale
```

Open the Route URL in a browser — the storefront loads (v1 blue or v2 green depending on route weight).

### Key Points
- All services running at 1 replica
- cart-service has only 10m CPU and 32Mi memory requested
- HPAs exist but are capped at maxReplicas=1
- VPA is in `Off` mode (observe only)

---

## Act 2: "VPA Tells the Truth" (5 min)

**Talking Point**: VPA eliminates resource guessing. Use Off mode for CI/CD integration.

### Run

```bash
./scripts/03-show-vpa.sh
```

The script patches `loadgen-config` to set light load (10 users) and starts the load generator.

### Show
- Current undersized resource requests (10m CPU, 32Mi memory)
- VPA recommendations after light traffic (~200m CPU, ~128Mi memory)
- Switch VPA to Auto → pods restart with right-sized resources

### Key Points
- `Off` mode: safe for production — just recommendations, no changes
- `Auto` mode: applies recommendations by evicting and recreating pods
- VPA recommendations feed into CI/CD to update deployment manifests
- Show: `oc get vpa cart-service -n shopscale -o yaml`

---

## Act 3: "Traffic Surge — HPA to the Rescue" (7 min)

**Talking Point**: Three different scaling strategies tuned to each service's bottleneck.

### Run

```bash
./scripts/04-start-load.sh 100 5
```

The script updates `loadgen-config` ConfigMap with the specified user count and spawn rate, then restarts the load generator deployment to pick up the new values.

### Watch
- Terminal shows HPA status updating every 10 seconds
- Open OpenShift Console → Observe → Dashboards → "ShopScale - Autoscaling Overview"
- Watch replica counts climb for:
  - **web-frontend**: CPU-based scaling (50% target)
  - **product-catalog**: CPU-based scaling (50% target)
  - **order-service**: Memory-based scaling (60% target)

### Adjust Load at Runtime

```bash
# Increase to 200 users without redeploying
oc patch configmap loadgen-config -n shopscale --type='merge' \
  -p '{"data":{"LOCUST_USERS":"200","LOCUST_SPAWN_RATE":"10"}}'
oc rollout restart deployment load-generator -n shopscale
```

### Stop Load

```bash
./scripts/04-stop-load.sh
```

### Key Points
- `stabilizationWindowSeconds: 30` makes scale-up fast for demo (not production-recommended)
- Memory HPA triggers because order-service allocates 5MB per request
- Load settings are stored in `loadgen-config` ConfigMap — changes require a rollout restart
- Show: `oc get hpa -n shopscale -w` in a separate terminal

---

## Act 4: "The Legacy VM" (5 min)

**Talking Point**: Modernize at your own pace — VMs are first-class citizens.

### Show

```bash
# Show the VM
oc get vmi -n shopscale

# SSH into the VM
virtctl ssh fedora@payment-gateway -n shopscale

# Inside the VM, show the Flask app
systemctl status payment-gateway
curl localhost:8080/health

# Exit the VM
exit
```

### Key Points
- VM exposed via standard Kubernetes Service
- Pod-to-VM communication uses the same DNS and networking
- OpenTelemetry instrumented — traces span across pod and VM boundaries
- `virtctl console` and `virtctl ssh` for VM access

### 4a: Distributed Tracing Across the VM Boundary

```bash
./scripts/06a-vm-tracing.sh
```

- Sends checkout requests through the full chain: web-frontend → order-service → payment-gateway (VM)
- Open Observe → Traces and filter by `service.name = payment-gateway`
- Show the trace waterfall — the `process_payment_legacy` span runs **inside the VM**
- Highlight that the traceparent header propagated seamlessly across the container-to-VM boundary

### 4b: Simulated VM Failure and Alert Recovery

```bash
./scripts/06b-vm-failure.sh
```

- Script stops the payment-gateway VM
- order-service gracefully degrades (falls back to mock payment success)
- `PaymentGatewayDown` alert fires after ~1 minute (show in Observe → Alerting)
- Script restarts the VM and verifies recovery
- Alert resolves automatically

**Talking Point**: Prometheus alerts work identically for VMs and containers. Graceful degradation means the storefront stays up even when the legacy system is down.

### 4c: Live Migration — Zero Downtime

```bash
./scripts/06c-vm-migration.sh
```

- Script starts continuous health checks against the VM (1/second)
- Triggers a live migration to another worker node
- Monitors migration progress in real time
- Reports results: before/after node and **zero failed health checks**

**Talking Point**: Live migration lets you drain nodes for maintenance without affecting VM workloads. The same VM, same IP, same connections — just a different host.

**Prerequisite**: Requires at least 2 worker nodes.

---

## Act 5: "A/B Testing at the Platform Layer" (5 min)

**Talking Point**: No service mesh needed — Routes give you A/B with one command.

### Run

```bash
./scripts/05-ab-test.sh
```

### Show
- Open two browser tabs — refresh to see v1 (blue) and v2 (green)
- Script shifts weights: 80/20 → 50/50 → 0/100 → 80/20
- Each shift takes effect immediately

### Key Points
- Uses Route `alternateBackends` with weight-based splitting
- `oc set route-backends` — single command to adjust
- No service mesh, no code changes, no redeployment
- OpenShift Console dashboards show traffic split between v1 and v2

---

## Act 6: "Full Observability" (5 min)

**Talking Point**: Metrics + traces + logs all correlated across the platform.

### Run

```bash
./scripts/06-observe.sh
```

The script prints console URLs, useful PromQL/LogQL queries, and current cluster status. All of this information is also available in the web UI at `/dashboard/observability`.

### Show

**Metrics (OpenShift Console → Observe → Metrics)**:
- HPA replica counts, VPA recommendations, resource usage
- Per-service request rates and latency

**Traces (OpenShift Console → Observe → Traces)**:
- End-to-end request trace through all services including VM
- Show latency breakdown per service
- Filter by `service.name = payment-gateway` to see traces crossing the VM boundary

**Logs (OpenShift Console → Observe → Logs)**:
- Filter by namespace: `shopscale`
- Filter by error status: `|= "ERROR"` or `| status="declined"`

**Alerts (OpenShift Console → Observe → Alerting)**:
- `HPAMaxReplicasReached` — HPA at capacity ceiling for 2+ minutes
- `HighErrorRate` — web-frontend >5% error rate for 2+ minutes
- `PaymentGatewayDown` — payment gateway VM unreachable for 1+ minute

### Web UI

The observability guide is also available as a web page with copyable queries:
- Dashboard: `/dashboard`
- Dashboard Guide: `/dashboard/help`
- Observability Guide: `/dashboard/observability`

---

## Cleanup

```bash
./scripts/07-cleanup.sh
```
