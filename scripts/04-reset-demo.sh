#!/bin/bash
# ShopScale Demo - Reset to Starting State
# Stops load, recaps HPAs, scales all services back to 1 replica.
# Does not delete any resources.
source "$(dirname "$0")/common.sh"

section "Resetting Demo to Starting State"

# Stop load generator
info "Stopping load generator..."
oc scale deployment load-generator -n "$NAMESPACE" --replicas=0
success "Load generator stopped"
echo ""

# Reset load profile to default
info "Resetting load profile to ramp/100 users..."
oc patch configmap loadgen-config -n "$NAMESPACE" --type='merge' \
    -p '{"data":{"LOCUST_USERS":"100","LOCUST_PROFILE":"ramp"}}' 2>/dev/null || true
echo ""

# Recap HPAs to maxReplicas=1 (demo-start state)
info "Capping HPAs to maxReplicas=1..."
oc patch hpa web-frontend-v1 -n "$NAMESPACE" --type='merge' -p '{"spec":{"maxReplicas":1}}'
oc patch hpa product-catalog -n "$NAMESPACE" --type='merge' -p '{"spec":{"maxReplicas":1}}'
oc patch hpa order-service -n "$NAMESPACE" --type='merge' -p '{"spec":{"maxReplicas":1}}'
success "HPAs capped"
echo ""

# Scale to 0 first to kill all existing pods (clears accumulated memory)
info "Scaling services to 0..."
for deploy in web-frontend-v1 product-catalog cart-service order-service; do
    oc scale deployment "$deploy" -n "$NAMESPACE" --replicas=0
done
sleep 5

# Scale back to 1 — fresh pods with clean memory
info "Scaling services to 1 replica..."
for deploy in web-frontend-v1 product-catalog cart-service order-service; do
    oc scale deployment "$deploy" -n "$NAMESPACE" --replicas=1
done

info "Waiting for pods..."
for deploy in web-frontend-v1 product-catalog cart-service order-service; do
    oc rollout status deployment "$deploy" -n "$NAMESPACE" --timeout=120s 2>/dev/null || true
done
success "All services running with 1 fresh replica"
echo ""

# Show final state
info "Current state:"
oc get hpa -n "$NAMESPACE" 2>/dev/null || true
echo ""
oc get pods -n "$NAMESPACE" -l 'app in (web-frontend,product-catalog,cart-service,order-service)' 2>/dev/null || true
echo ""

success "Demo reset to starting state. Ready to run again."
