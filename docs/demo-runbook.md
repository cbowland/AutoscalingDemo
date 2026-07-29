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
- **`deploy/base/config/loadgen.env`** → `loadgen-config` ConfigMap (target host, user count, spawn rate, profile)

Stage overlays can override values (e.g. `demo-full` sets 100 users). To change at runtime:

```bash
oc patch configmap shopscale-config -n shopscale --type='merge' \
  -p '{"data":{"OTEL_EXPORTER_OTLP_ENDPOINT":"http://otel-collector:4317"}}'
```

Observability resources (PrometheusRules, Tempo) are included in the Kustomize base. Logging requires a separate setup step:

```bash
./scripts/00-setup-logging.sh    # LokiStack + ClusterLogForwarder + logging UIPlugin
```

This deploys a LokiStack (`1x.extra-small`) with MinIO S3 backend and a ClusterLogForwarder that routes application logs. COO UIPlugins (distributed tracing, dashboards, logging) are applied by `scripts/02-deploy-base.sh`.

---

## Demo Paths

| Path | Duration | Acts |
|------|----------|------|
| **Quick** | 10 min | Act 1 + Act 2 (step profile only) + Grafana pointer |
| **Standard** | 20 min | Act 1 + Act 2 (all profiles) + Act 3 (observability) |
| **Full** | 35 min | Standard + optional modules (VPA, A/B, VM) |
| **Analysis-only** | 15 min | Act 1 + load with `--no-scale` + observe HPA recommendations without scaling |

---

## Act 1: "The Undersized Deployment" (3-5 min)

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
- Open `/dashboard` to show the Live View

---

## Act 2: "HPA Capacity Analysis" (10-18 min)

**Talking Point**: HPA behavior reveals your application's scaling characteristics — CPU saturation curves, memory accumulation patterns, and scaling efficiency.

### Run

```bash
./scripts/03-capacity-analysis.sh
```

The script runs three load profiles interactively with pauses between each.

For a single profile only:
```bash
./scripts/03-capacity-analysis.sh --profile step
./scripts/03-capacity-analysis.sh --profile spike
./scripts/03-capacity-analysis.sh --profile wave
```

You can also run profiles via the start-load script:
```bash
./scripts/04-start-load.sh 100 5 wave      # [users] [spawn_rate] [profile]
./scripts/04-start-load.sh 100 5 spike
./scripts/04-start-load.sh --no-scale 100 5 wave   # analysis-only (no scaling)
```

Or click the profile buttons on `/dashboard/analysis` in the browser.

All profiles run continuously until stopped with `./scripts/04-stop-load.sh` or Ctrl+C.

### Show

Open `/dashboard/analysis` in browser — time-series charts updating in real-time.

**Step profile** (~4 min):
- Clean staircase: 25% → 50% → 75% → 100% of target users (60s per step)
- Watch each HPA react at different thresholds
- Note: CPU-based HPAs (web-frontend, product-catalog) scale at 50% utilization
- Note: Memory-based HPA (order-service) scales at 60% — memory is "stickier"

**Spike profile** (~2 min, optional after step):
- Sudden traffic surge tests HPA reaction time
- Watch the scale-down stabilization window (60s) — pods stay up to avoid flapping
- Discuss the cost of over-provisioning vs. cold-start latency

**Wave profile** (~2 min, optional after step):
- Sinusoidal oscillation reveals whether stabilization windows are tuned correctly
- Does the HPA "flap" or stay stable?

### Analysis Summary Panel
- **Time-to-first-scale**: seconds between threshold crossing and first scale event
- **Provisioning ratio**: current utilization / target (green 0.5-0.9, amber <0.5, red >0.9)
- **Peak utilization**: highest recorded per HPA

### Then Show Grafana

Open OCP Console → Observe → Dashboards → "ShopScale - HPA Capacity Analysis"

Point out: this is the same data, using the platform's built-in tools.

> "Your teams can build these dashboards for their own workloads — no additional tooling required."

### Key Points
- Step profile makes it easy to identify the exact scaling threshold for each service
- Spike reveals over-provisioning cost — pods stay up during the 60s stabilization window
- Wave shows whether your stabilization windows are tuned correctly
- Grafana dashboard is built-in to OCP — demonstrates platform value
- Show: `oc get hpa -n shopscale -w` in a separate terminal

---

## Act 3: "Observability Deep Dive" (7 min)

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

**Alerts (OpenShift Console → Observe → Alerts)**:
- `HPAMaxReplicasReached` — HPA at capacity ceiling for 2+ minutes
- `HighErrorRate` — web-frontend >5% error rate for 2+ minutes
- `PaymentGatewayDown` — payment gateway VM unreachable for 1+ minute

### Web UI

- Dashboard: `/dashboard`
- Scaling Analysis: `/dashboard/analysis`
- Dashboard Guide: `/dashboard/help`
- Observability Guide: `/dashboard/observability`

---

## Optional Modules

Each module is self-contained. Run any combination based on customer interest.

### VPA Right-Sizing (5 min)

**Talking Point**: VPA eliminates resource guessing. Use Off mode for CI/CD integration.

```bash
./scripts/05-optional-vpa.sh
```

**Show:**
- Current undersized resource requests (10m CPU, 32Mi memory)
- VPA recommendations after light traffic (~200m CPU, ~128Mi memory)
- Switch VPA to Auto → pods restart with right-sized resources

**Key Points:**
- `Off` mode: safe for production — just recommendations, no changes
- `Auto` mode: applies recommendations by evicting and recreating pods
- VPA recommendations feed into CI/CD to update deployment manifests
- Show: `oc get vpa cart-service -n shopscale -o yaml`

### A/B Testing (5 min)

**Talking Point**: No service mesh needed — Routes give you A/B with one command.

```bash
./scripts/05-optional-ab-test.sh
```

**Show:**
- Open two browser tabs — refresh to see v1 (blue) and v2 (green)
- Script shifts weights: 80/20 → 50/50 → 0/100 → 80/20

**Key Points:**
- Uses Route `alternateBackends` with weight-based splitting
- `oc set route-backends` — single command to adjust
- No service mesh, no code changes, no redeployment

### VM Scenarios (5 min each, pick one)

**Talking Point**: Modernize at your own pace — VMs are first-class citizens.

**VM Tracing** — Distributed traces across container-to-VM boundary:
```bash
./scripts/05-optional-vm-tracing.sh
```

**VM Failure** — Simulated failure, alert firing, recovery:
```bash
./scripts/05-optional-vm-failure.sh
```

**VM Migration** — Live migration with zero-downtime health checks:
```bash
./scripts/05-optional-vm-migration.sh
```
Prerequisite: Requires at least 2 worker nodes.

---

## Resetting Between Demos

To reset the cluster to its starting state (all pods at 1 replica, HPAs capped, memory cleared) without deleting any resources:

```bash
./scripts/04-reset-demo.sh
```

This stops the load generator, recaps all HPAs to `maxReplicas: 1`, scales services to 0 then back to 1 (clearing accumulated memory), and waits for pods to be ready.

## Load Without Scaling (Analysis-Only Mode)

To run load and observe what HPAs *would* do without actually scaling:

```bash
./scripts/04-start-load.sh --no-scale
```

HPAs stay capped at `maxReplicas: 1` but still report utilization and desired replicas. Open `/dashboard/analysis` to see the metrics. This is useful for the HPA-as-diagnostic-tool narrative.

## Slide Decks

Two standalone HTML slide decks are included for presenting:

- **`shopscale-autoscaling-deck.html`** — Full platform overview (autoscaling, VPA, VMs, A/B testing, observability)
- **`shopscale-hpa-deep-dive.html`** — Focused on using HPA as a diagnostic tool for workload analysis and capacity planning

Open either file in a browser. Arrow keys or click to navigate. Press N for presenter notes.

## Cleanup

```bash
./scripts/07-cleanup.sh
```
