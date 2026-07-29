# ShopScale - OpenShift Autoscaling Demo

An e-commerce storefront demo showcasing OpenShift autoscaling (HPA + VPA), OpenShift Virtualization (VMs), observability (Tempo + Loki), and A/B testing (Route weights).

## Architecture

```
User / Load Generator
    |
    v
OpenShift Route (A/B: 80% v1 / 20% v2)
    |
    v
web-frontend (v1 or v2)  ──HPA (CPU)
    |
    +──> product-catalog   ──HPA (CPU)
    +──> cart-service       ──VPA (Off → Auto)
    +──> order-service      ──HPA (memory)
              |
              +──> payment-gateway VM (KubeVirt, Fedora)
```

| Component | Runtime | Autoscaling | Key Demo Point |
|---|---|---|---|
| `web-frontend` (v1 + v2) | Pod | HPA (CPU) | A/B traffic split via Route weights |
| `product-catalog` | Pod | HPA (CPU) | CPU-based scaling, 1-8 replicas |
| `cart-service` | Pod | VPA | Undersized → VPA recommends → Auto mode applies |
| `order-service` | Pod | HPA (memory) | Allocates memory buffers per request |
| `payment-gateway` | KubeVirt VM | None | Legacy VM with OTel tracing, live migration, failure simulation |
| `load-generator` | Pod | None | Locust-based traffic simulation (ramp/step/spike/wave profiles) |

## Prerequisites

- OpenShift 4.14+
- `podman` for building images
- `virtctl` CLI for VM access

### Required Operators

| Operator | Purpose |
|---|---|
| OpenShift Virtualization | payment-gateway VM (KubeVirt) |
| VerticalPodAutoscaler | cart-service VPA |
| Tempo Operator | Distributed tracing (TempoStack) |
| Red Hat build of OpenTelemetry | OTLP collector bridging apps to Tempo |
| Loki Operator | Log aggregation (requires S3 backend) |
| OpenShift Logging | Log forwarding |
| Cluster Observability Operator | Console UI plugins (dashboards, tracing, logging) |

Install all operators and enable user workload monitoring with a single command:

```bash
make operators
```

Then set up the logging stack (LokiStack + ClusterLogForwarder):

```bash
./scripts/00-setup-logging.sh
```

Then verify: `make prereqs`

## Quick Start

### Default cluster (OpenShift internal registry)

```bash
make setup                    # prereqs → build → deploy → verify
```

### New cluster

```bash
# 1. Create a cluster config
make new-cluster CLUSTER=my-cluster
# Edit deploy/overlays/clusters/my-cluster/cluster.env (namespace, registry)
# Edit deploy/overlays/clusters/my-cluster/kustomization.yaml (stage, image overrides)

# 2. Build and deploy
make setup CLUSTER=my-cluster
```

### Run the demo

```bash
./scripts/03-capacity-analysis.sh        # Act 2: HPA capacity analysis (step/spike/wave)
./scripts/04-start-load.sh               # Act 3: Traffic surge with HPA scaling enabled
./scripts/04-start-load.sh --no-scale    # Load without scaling (analysis-only mode)
./scripts/04-stop-load.sh               # Stop load generator
./scripts/04-reset-demo.sh              # Reset to starting state (recap HPAs, scale to 1)
./scripts/06-observe.sh                  # Observability URLs and queries

make clean CLUSTER=my-cluster            # Tear down
```

### All Make targets

```
make help
```

## Demo Narrative

| Path | Duration | Description |
|------|----------|-------------|
| **Quick** | 10 min | Undersized deployment + step profile + Grafana pointer |
| **Standard** | 20 min | All load profiles + observability deep dive |
| **Full** | 35 min | Standard + VPA, A/B testing, VM modules |
| **Analysis-only** | 15 min | Load with `--no-scale` — observe HPA recommendations without scaling |

### Acts

1. **The Undersized Deployment** (3-5 min) — Everything works at low traffic, but resource requests are guesses
2. **HPA Capacity Analysis** (4-10 min) — Step/spike/wave profiles reveal scaling thresholds and workload characteristics
3. **Observability Deep Dive** (7 min) — Metrics, traces, and logs all correlated
4. **Optional Modules** — VPA right-sizing, A/B testing, VM scenarios (tracing, failure, migration)

### Reset Between Demos

```bash
./scripts/04-reset-demo.sh    # Recaps HPAs, scales to 1, clears memory
```

See [docs/demo-runbook.md](docs/demo-runbook.md) for the full step-by-step walkthrough with talking points.

### Slide Decks

- `shopscale-autoscaling-deck.html` — Full platform overview
- `shopscale-hpa-deep-dive.html` — HPA workload analysis deep dive

## Project Structure

```
AutoscalingDemo/
├── apps/                    # Application source code
│   ├── web-frontend/        # Flask + HTML templates (v1 blue, v2 green)
│   ├── product-catalog/     # Flask, CPU-heavy product listing
│   ├── cart-service/        # Flask, CPU-heavy serialization (VPA target)
│   ├── order-service/       # Flask, memory allocation (memory HPA target)
│   ├── payment-gateway/     # Flask app + cloud-init (runs in VM)
│   └── load-generator/      # Locust user journey
├── deploy/
│   ├── base/                    # Kustomize base manifests
│   │   ├── config/              # Env files for configMapGenerator
│   │   │   ├── shared.env       # OTLP endpoint, service URLs
│   │   │   └── loadgen.env      # Load generator defaults
│   │   └── observability/       # PrometheusRules, TempoStack, OTEL Collector, LokiStack
│   └── overlays/
│       ├── stages/              # Demo phase configs
│       │   ├── demo-start/      # Undersized, VPA=Off, HPA=disabled
│       │   └── demo-full/       # VPA=Auto, HPA enabled, load on
│       └── clusters/            # Per-cluster configs
│           └── example/         # Template (copy for new clusters)
│               ├── kustomization.yaml  # Stage, namespace, images
│               └── cluster.env         # Script-level settings
├── observability/               # Reference copies + cluster-scoped
│   ├── prometheus/              # PrometheusRules
│   ├── console-plugins/         # COO UIPlugins (tracing, dashboards, logging)
│   ├── dashboards/              # Grafana JSON dashboards
│   ├── tracing/                 # TempoStack CR
│   └── logging/                 # LokiStack + ClusterLogForwarder
├── scripts/                 # Demo automation scripts
└── docs/                    # Runbook and architecture docs
```

## Configuration

Configuration is managed at two levels: shared ConfigMaps for OpenShift deployments, and `.env` files for local development.

### Cluster Overlays

Each cluster gets its own overlay directory under `deploy/overlays/clusters/`. A cluster overlay combines:

1. **A stage** (`demo-start` or `demo-full`) — controls replicas, VPA mode, HPA limits
2. **Cluster-specific settings** — namespace, image registry overrides
3. **A `cluster.env`** — script-level settings (namespace, registry for builds)

Create a new cluster config:

```bash
make new-cluster CLUSTER=my-cluster
```

This copies the `example/` template. Edit two files:

- **`cluster.env`** — `NAMESPACE`, `REGISTRY`, `REGISTRY_EXTERNAL` (used by build/deploy scripts)
- **`kustomization.yaml`** — stage selection, `namespace:` override, `images:` registry mapping

### Kustomize Features

**configMapGenerator** — ConfigMaps generated from `.env` files:

| ConfigMap | Source | Variables |
|---|---|---|
| `shopscale-config` | `deploy/base/config/shared.env` | `OTEL_EXPORTER_OTLP_ENDPOINT`, service URLs |
| `loadgen-config` | `deploy/base/config/loadgen.env` | `LOCUST_HOST`, `LOCUST_USERS`, `LOCUST_SPAWN_RATE`, `LOCUST_PROFILE` |

Stage overlays can override with their own env files (e.g. `demo-full` sets 100 users).

**Namespace transformer** — set once in `deploy/base/kustomization.yaml`, applied to all resources. Cluster overlays can override it.

**Images transformer** — deployments use short names (`shopscale/web-frontend:latest`). The base maps these to the OpenShift internal registry. Cluster overlays remap to any registry:

```yaml
# In deploy/overlays/clusters/my-cluster/kustomization.yaml
images:
- name: shopscale/web-frontend
  newName: quay.io/myorg/web-frontend
```

**Observability** — PrometheusRules and Tempo are part of the Kustomize base. LokiStack and ClusterLogForwarder are deployed via `scripts/00-setup-logging.sh` into the `openshift-logging` namespace. COO UIPlugins (distributed tracing, dashboards, logging) are applied by `scripts/02-deploy-base.sh` from `observability/console-plugins/`.

### Local Development (.env files)

Each service supports a `.env` file via `python-dotenv`. Copy the example and customize:

```bash
cp apps/web-frontend/.env.example apps/web-frontend/.env
```

| Service | Key Variables |
|---|---|
| `web-frontend` | `OTEL_EXPORTER_OTLP_ENDPOINT`, `VERSION`, `PRODUCT_CATALOG_URL`, `CART_SERVICE_URL`, `ORDER_SERVICE_URL` |
| `order-service` | `OTEL_EXPORTER_OTLP_ENDPOINT`, `PAYMENT_GATEWAY_URL` |
| `payment-gateway` | `OTEL_EXPORTER_OTLP_ENDPOINT` |
| `product-catalog` | `OTEL_EXPORTER_OTLP_ENDPOINT` |
| `cart-service` | `OTEL_EXPORTER_OTLP_ENDPOINT` |
| `load-generator` | `TARGET_HOST` |

See each service's `.env.example` for defaults. `.env` files are gitignored.

> **Note**: `.env` files are only used for local development. On OpenShift, the Kustomize ConfigMaps take precedence since Kubernetes-injected env vars override `python-dotenv`.

## Customization

- **New cluster**: `make new-cluster CLUSTER=my-cluster`, edit `cluster.env` and `kustomization.yaml`
- **Different namespace**: Set `NAMESPACE` in `cluster.env` and uncomment `namespace:` in the cluster's `kustomization.yaml`
- **Different registry**: Uncomment and edit the `images:` section in the cluster's `kustomization.yaml`, set `REGISTRY_EXTERNAL` in `cluster.env`
- **Switch demo stage**: Change the stage resource path in the cluster's `kustomization.yaml` (`../../stages/demo-start` or `../../stages/demo-full`)
- **Load levels**: `make load CLUSTER=my-cluster USERS=200 SPAWN_RATE=10`
- **Service URLs / OTLP endpoint**: Edit `deploy/base/config/shared.env`
- **Dry run**: `make render CLUSTER=my-cluster` to see rendered YAML without applying

> **Note**: The PrometheusRules contain `namespace="shopscale"` in PromQL queries. If you change the namespace, update these in `deploy/base/observability/`.
