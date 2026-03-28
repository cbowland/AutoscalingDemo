#!/bin/bash
# ShopScale Demo - Cleanup
source "$(dirname "$0")/common.sh"

section "ShopScale Cleanup"

read -p "This will delete the '${NAMESPACE}' namespace and all resources. Continue? (y/N) " CONFIRM
if [[ "$CONFIRM" != [yY] ]]; then
    info "Cleanup cancelled."
    exit 0
fi

info "Stopping load generator..."
oc scale deployment load-generator -n "$NAMESPACE" --replicas=0 2>/dev/null || true

info "Deleting VM..."
oc delete vm payment-gateway -n "$NAMESPACE" --wait=false 2>/dev/null || true

info "Deleting namespace '${NAMESPACE}'..."
oc delete namespace "$NAMESPACE" --wait=true --timeout=120s 2>/dev/null || {
    warn "Namespace deletion timed out. It may still be terminating."
    warn "Check with: oc get namespace ${NAMESPACE}"
}

info "Cleaning up observability resources..."
oc delete -f "$(dirname "$0")/../observability/logging/" 2>/dev/null || true

info "Cleaning up cluster-scoped RBAC..."
oc delete clusterrolebinding shopscale-tempostack-traces 2>/dev/null || true
oc delete clusterrole shopscale-tempostack-traces 2>/dev/null || true
oc delete clusterrolebinding shopscale-loki-application-logs 2>/dev/null || true
oc delete clusterrole shopscale-loki-application-logs 2>/dev/null || true

success "Cleanup complete!"
