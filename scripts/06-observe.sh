#!/bin/bash
# ShopScale Demo - Act 6: Full Observability
source "$(dirname "$0")/common.sh"

section "Act 6: Full Observability"

# OpenShift Console URL
info "OpenShift Console:"
CONSOLE_URL=$(oc whoami --show-console 2>/dev/null || echo "N/A")
if [ "$CONSOLE_URL" != "N/A" ]; then
    echo "  ${CONSOLE_URL}"
else
    warn "Could not determine console URL"
fi
echo ""

# Distributed Tracing (COO UIPlugin)
info "Distributed Tracing (OpenShift Console):"
if [ "$CONSOLE_URL" != "N/A" ]; then
    echo "  ${CONSOLE_URL}/observe/traces"
else
    echo "  Navigate to: OpenShift Console > Observe > Traces"
fi
echo ""

# Dashboards (COO UIPlugin)
info "Dashboards (OpenShift Console):"
if [ "$CONSOLE_URL" != "N/A" ]; then
    echo "  ${CONSOLE_URL}/observe/dashboards"
else
    echo "  Navigate to: OpenShift Console > Observe > Dashboards"
fi
echo ""

# Logging (COO UIPlugin)
info "Logs (OpenShift Console):"
if [ "$CONSOLE_URL" != "N/A" ]; then
    echo "  ${CONSOLE_URL}/observe/logs"
else
    echo "  Navigate to: OpenShift Console > Observe > Logs"
fi
echo ""

# UIPlugin status
info "UIPlugin status:"
oc get uiplugins 2>/dev/null || warn "No UIPlugins found. Ensure the Cluster Observability Operator is installed."
echo ""

# Metrics queries
section "Useful PromQL Queries"
echo "  HPA Replicas:     kube_horizontalpodautoscaler_status_current_replicas{namespace=\"shopscale\"}"
echo "  VPA Recommendations: Use 'oc get vpa -n shopscale -o yaml' (kube-state-metrics may not expose VPA metrics)"
echo "  Web Frontend RPS: rate(web_frontend_requests_total{namespace=\"shopscale\"}[1m])"
echo "  Product Catalog RPS: rate(product_catalog_requests_total{namespace=\"shopscale\"}[1m])"
echo "  Cart Service RPS: rate(cart_requests_total{namespace=\"shopscale\"}[1m])"
echo "  Order Service RPS: rate(order_service_orders_total{namespace=\"shopscale\"}[1m])"
echo "  Memory Usage:     container_memory_working_set_bytes{namespace=\"shopscale\",container!=\"\"}"
echo ""

# Log queries
section "Useful LogQL Queries (Loki)"
echo '  All ShopScale logs:  {kubernetes_namespace_name="shopscale"}'
echo '  Errors only:         {kubernetes_namespace_name="shopscale"} |= "ERROR"'
echo '  Order service:       {kubernetes_namespace_name="shopscale", kubernetes_container_name="order-service"}'
echo '  Payment failures:    {kubernetes_namespace_name="shopscale"} | json | status="declined"'
echo ""

# Current status
section "Current Cluster Status"
echo "Pods:"
oc get pods -n "$NAMESPACE" -o wide
echo ""
echo "HPAs:"
oc get hpa -n "$NAMESPACE"
echo ""
echo "VPA:"
oc get vpa -n "$NAMESPACE" -o custom-columns='NAME:.metadata.name,MODE:.spec.updatePolicy.updateMode,CPU-TARGET:.status.recommendation.containerRecommendations[0].target.cpu,MEM-TARGET:.status.recommendation.containerRecommendations[0].target.memory' 2>/dev/null
echo ""
echo "VMs:"
oc get vmi -n "$NAMESPACE" 2>/dev/null || true
