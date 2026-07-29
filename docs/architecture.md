# ShopScale Architecture

## Service Communication

```
                    ┌──────────────────────┐
                    │   OpenShift Route    │
                    │  (A/B: v1=80/v2=20) │
                    └─────────┬────────────┘
                              │
                    ┌─────────▼────────────┐
                    │   web-frontend       │
                    │   (v1 blue/v2 green) │
                    │   HPA: CPU 50%       │
                    └─────────┬────────────┘
                              │
              ┌───────────────┼───────────────┐
              │               │               │
    ┌─────────▼──────┐ ┌─────▼──────┐ ┌──────▼─────────┐
    │ product-catalog│ │cart-service │ │ order-service  │
    │ HPA: CPU 50%   │ │ VPA: Off→  │ │ HPA: memory    │
    │ 1-8 replicas   │ │    Auto    │ │ 60% threshold  │
    └────────────────┘ └────────────┘ └──────┬─────────┘
                                             │
                                    ┌────────▼─────────┐
                                    │ payment-gateway  │
                                    │ (KubeVirt VM)    │
                                    │ Fedora + Flask   │
                                    └──────────────────┘
```

## Autoscaling Strategies

### HPA - CPU (web-frontend)
- Standard CPU utilization target (50%)
- Scales 1-5 replicas (capped to 1 in `demo-start` overlay)
- Fast stabilization (30s up, 60s down) for demo visibility

### HPA - CPU (product-catalog)
- Standard CPU utilization target (50%)
- Scales 1-8 replicas (capped to 1 in `demo-start` overlay)
- Fast stabilization (30s up, 60s down) for demo visibility
- Serves product data with descriptions (name, description, price, image)

### HPA - Memory (order-service)
- Each request allocates a 5MB buffer held for 2 seconds
- Memory utilization target: 60%
- Scales 1-5 replicas

### VPA (cart-service)
- Starts with intentionally undersized resources (10m CPU, 32Mi memory)
- VPA observes actual usage and recommends ~200m CPU, ~128Mi memory
- Demo switches from `Off` (recommendation only) to `Auto` (applies changes)

## OpenShift Virtualization

The payment-gateway runs as a KubeVirt VirtualMachine:
- Fedora 39 container disk
- cloud-init bootstraps Python, Flask app, OpenTelemetry tracing, and systemd service
- Exposed via standard Kubernetes Service (masquerade networking)
- Accessible from pods just like any other service
- Fully instrumented with OpenTelemetry — traces propagate across the container-to-VM boundary

### VM Demo Scenarios

1. **Distributed Tracing** (`06a-vm-tracing.sh`) — Sends checkout requests and shows traces flowing from web-frontend → order-service → payment-gateway (VM). The `process_payment_legacy` span runs inside the VM with payment status attributes.

2. **Simulated Failure** (`06b-vm-failure.sh`) — Stops the VM to trigger the `PaymentGatewayDown` alert, demonstrates order-service graceful degradation (mock payment fallback), then restarts the VM and shows alert recovery.

3. **Live Migration** (`06c-vm-migration.sh`) — Triggers a live migration of the VM to another node while running continuous health checks. Proves zero-downtime migration — the VM moves between nodes without dropping a single request.

## Observability Stack

- **Metrics**: User workload monitoring → Prometheus → ServiceMonitors → OpenShift Console (COO Dashboards UIPlugin)
- **Traces**: OpenTelemetry SDK → OTLP → OpenTelemetry Collector → TempoStack gateway (bearer token auth) → OpenShift Console (COO Distributed Tracing UIPlugin)
- **Logs**: Structured JSON → ClusterLogForwarder (collector) → LokiStack (1x.extra-small, MinIO S3 backend) → OpenShift Console (COO Logging UIPlugin)
- **Alerts**: PrometheusRules for HPA max replicas, high error rates, payment gateway down

### Tracing Architecture

```
Application Pods (shopscale namespace)
    |  (OTLP gRPC, no TLS)
    v
OpenTelemetry Collector "otel" (shopscale namespace)
    |  (OTLP gRPC, TLS + bearer token, x-scope-orgid=shopscale)
    v
TempoStack Gateway "tempo-shopscale" (shopscale namespace)
    |  (mTLS, internal)
    v
TempoStack Distributor → Ingester → S3 (MinIO)
    |
    v
OpenShift Console (Observe > Traces)
```

The OpenTelemetry Collector bridges application traces to the TempoStack. Apps send traces without authentication to the collector on port 4317. The collector adds the bearer token and tenant header, then forwards to the Tempo gateway over TLS.

### Logging Architecture

```
Application Pods (shopscale namespace)
    |  (stdout/stderr)
    v
ClusterLogForwarder "collector" (openshift-logging)
    |  (application pipeline)
    v
LokiStack "logging-loki" (openshift-logging)
    |  (S3 storage via MinIO)
    v
OpenShift Console (Observe > Logs)
```

The logging stack is deployed separately from the application via `scripts/00-setup-logging.sh`. MinIO provides the S3 backend and is deployed by `scripts/00-install-operators.sh`.

## Load Profiles

The load generator (Locust) supports four profiles controlled by the `LOCUST_PROFILE` environment variable:

| Profile | Pattern | Duration | What It Reveals |
|---------|---------|----------|-----------------|
| `ramp` | Linear ramp to target users (default) | Continuous | Steady-state capacity |
| `step` | 25% → 50% → 75% → 100% (60s per step) | ~4 min | Exact scaling thresholds per HPA |
| `spike` | 100% → 10% → repeat | ~2 min | HPA reaction time and stabilization cost |
| `wave` | Sinusoidal 20% ↔ 100% | ~2 min | Stabilization window tuning, flapping detection |

Profiles are set via the Analysis dashboard buttons (`/dashboard/analysis`), the `03-capacity-analysis.sh` script, or by patching the `loadgen-config` ConfigMap directly.

### Analysis-Only Mode

Run `./scripts/04-start-load.sh --no-scale` to generate load with HPAs capped at `maxReplicas: 1`. The HPAs report utilization and desired replicas but cannot scale. This supports the HPA-as-diagnostic-tool narrative.

## A/B Testing

Uses OpenShift Route `alternateBackends` with weight-based splitting:
- Two separate Deployments (v1, v2) with distinct Services
- Route distributes traffic by weight percentage
- Adjustable via `oc set route-backends` — no service mesh required
