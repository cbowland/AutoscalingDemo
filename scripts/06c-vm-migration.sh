#!/bin/bash
# ShopScale Demo - VM Live Migration: Zero-Downtime Node Migration
source "$(dirname "$0")/common.sh"

section "Live Migration — Zero Downtime VM Migration"

ROUTE_URL=$(get_route_url)
CONSOLE_URL=$(oc whoami --show-console 2>/dev/null || echo "N/A")

# Check VM is running
info "Checking payment-gateway VM status..."
VM_STATUS=$(oc get vmi payment-gateway -n "$NAMESPACE" -o jsonpath='{.status.phase}' 2>/dev/null || echo "NotFound")
if [ "$VM_STATUS" != "Running" ]; then
    error "Payment gateway VM is not running (status: ${VM_STATUS})"
    exit 1
fi

CURRENT_NODE=$(oc get vmi payment-gateway -n "$NAMESPACE" -o jsonpath='{.status.nodeName}' 2>/dev/null)
success "Payment gateway VM is running on node: ${CURRENT_NODE}"
echo ""

# Check we have multiple nodes (migration needs at least 2 worker nodes)
WORKER_COUNT=$(oc get nodes -l node-role.kubernetes.io/worker --no-headers 2>/dev/null | wc -l)
if [ "$WORKER_COUNT" -lt 2 ]; then
    warn "Live migration requires at least 2 worker nodes (found: ${WORKER_COUNT})"
    warn "The migration will be attempted but may fail if there is no suitable target node"
fi
echo ""

# Start background traffic to prove zero downtime
info "Starting background health checks to prove zero downtime..."
HEALTH_LOG=$(mktemp)
(
    COUNT=0
    FAIL=0
    while true; do
        RESULT=$(oc exec -n "$NAMESPACE" deploy/order-service -- \
            curl -s -o /dev/null -w '%{http_code}' http://payment-gateway:8080/health 2>/dev/null || echo "000")
        ((COUNT++)) || true
        if [ "$RESULT" != "200" ]; then
            ((FAIL++)) || true
            echo "$(date '+%H:%M:%S') FAIL (HTTP ${RESULT})" >> "$HEALTH_LOG"
        fi
        echo "${COUNT} ${FAIL}" > "${HEALTH_LOG}.stats"
        sleep 1
    done
) &
HEALTH_PID=$!
trap "kill $HEALTH_PID 2>/dev/null; rm -f '$HEALTH_LOG' '${HEALTH_LOG}.stats'" EXIT
echo "  Health check running in background (PID: ${HEALTH_PID})"
echo ""

# Trigger live migration
read -p "Press Enter to trigger live migration..."
echo ""
info "Triggering live migration of payment-gateway VM..."
oc virt migrate payment-gateway -n "$NAMESPACE" 2>/dev/null || \
    oc create -f - <<EOF
apiVersion: kubevirt.io/v1
kind: VirtualMachineInstanceMigration
metadata:
  generateName: payment-gateway-migration-
  namespace: ${NAMESPACE}
spec:
  vmiName: payment-gateway
EOF
echo ""

# Monitor migration progress
info "Monitoring migration progress..."
MIGRATED=false
for i in $(seq 1 60); do
    MIGRATION_STATE=$(oc get vmim -n "$NAMESPACE" --sort-by=.metadata.creationTimestamp -o jsonpath='{.items[-1].status.phase}' 2>/dev/null || echo "Unknown")
    TARGET_NODE=$(oc get vmi payment-gateway -n "$NAMESPACE" -o jsonpath='{.status.migrationState.targetNode}' 2>/dev/null || echo "")

    case "$MIGRATION_STATE" in
        Succeeded)
            MIGRATED=true
            break
            ;;
        Failed)
            error "Migration failed!"
            oc get vmim -n "$NAMESPACE" --sort-by=.metadata.creationTimestamp -o jsonpath='{.items[-1].status}' 2>/dev/null
            break
            ;;
        *)
            printf "\r  Status: %-20s Target node: %-30s" "$MIGRATION_STATE" "${TARGET_NODE:-pending}"
            ;;
    esac
    sleep 2
done
echo ""
echo ""

if [ "$MIGRATED" = "true" ]; then
    NEW_NODE=$(oc get vmi payment-gateway -n "$NAMESPACE" -o jsonpath='{.status.nodeName}' 2>/dev/null)
    success "Migration complete!"
    echo "  Before: ${CURRENT_NODE}"
    echo "  After:  ${NEW_NODE}"
else
    warn "Migration did not complete within timeout — check status with: oc get vmim -n $NAMESPACE"
fi
echo ""

# Stop health checks and show results
kill $HEALTH_PID 2>/dev/null
sleep 1

if [ -f "${HEALTH_LOG}.stats" ]; then
    read TOTAL FAILURES < "${HEALTH_LOG}.stats"
    echo ""
    section "Health Check Results"
    info "Total health checks: ${TOTAL:-0}"
    if [ "${FAILURES:-0}" -eq 0 ]; then
        success "Failed checks: 0 — ZERO DOWNTIME confirmed!"
    else
        warn "Failed checks: ${FAILURES}"
        echo ""
        info "Failed check details:"
        cat "$HEALTH_LOG" 2>/dev/null
    fi
fi
echo ""

if [ "$CONSOLE_URL" != "N/A" ]; then
    info "View VM details in the console:"
    echo "  ${CONSOLE_URL}/k8s/ns/${NAMESPACE}/kubevirt.io~v1~VirtualMachine/payment-gateway"
fi
echo ""

success "Live migration demo complete!"
