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
    │ HPA: custom    │ │ VPA: Off→  │ │ HPA: memory    │
    │ metric (RPS)   │ │    Auto    │ │ 60% threshold  │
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
- Scales 1-5 replicas
- Fast stabilization (30s up, 60s down) for demo visibility

### HPA - Custom Metric (product-catalog)
- Exposes `product_catalog_requests_total` Prometheus counter
- prometheus-adapter converts to `http_requests_per_second` via custom metrics API
- Scales when rate exceeds 10 req/s per pod
- Scales 1-8 replicas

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
- cloud-init bootstraps Python, Flask app, and systemd service
- Exposed via standard Kubernetes Service (masquerade networking)
- Accessible from pods just like any other service

## Observability Stack

- **Metrics**: User workload monitoring → Prometheus → ServiceMonitors → OpenShift Console (COO Dashboards UIPlugin)
- **Traces**: OpenTelemetry SDK → OTLP → Tempo → OpenShift Console (COO Distributed Tracing UIPlugin)
- **Logs**: Structured JSON → Loki via ClusterLogForwarder → OpenShift Console (COO Logging UIPlugin)
- **Alerts**: PrometheusRules for HPA max replicas, VPA drift, error rates

## A/B Testing

Uses OpenShift Route `alternateBackends` with weight-based splitting:
- Two separate Deployments (v1, v2) with distinct Services
- Route distributes traffic by weight percentage
- Adjustable via `oc set route-backends` — no service mesh required
