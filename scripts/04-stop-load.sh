#!/bin/bash
# ShopScale Demo - Stop Load Test
source "$(dirname "$0")/common.sh"

section "Stopping Load Test"

info "Scaling down load generator..."
oc scale deployment load-generator -n "$NAMESPACE" --replicas=0

success "Load generator stopped"
echo ""

info "Current HPA status:"
oc get hpa -n "$NAMESPACE" 2>/dev/null || true
echo ""
info "HPAs will scale down after stabilization window (60s)"
