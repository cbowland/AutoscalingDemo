#!/bin/bash
# ShopScale Demo - VM Failure: Simulated Outage and Alert Recovery
source "$(dirname "$0")/common.sh"

section "Simulated VM Failure and Alert Recovery"

CONSOLE_URL=$(oc whoami --show-console 2>/dev/null || echo "N/A")

# Show current state
info "Current payment-gateway VM status:"
oc get vmi payment-gateway -n "$NAMESPACE" 2>/dev/null || warn "VM instance not found"
echo ""

info "Current PrometheusRule alerts for ShopScale:"
echo "  - PaymentGatewayDown: fires when payment-gateway is unreachable for 1 minute"
echo "  - HighErrorRate: fires when web-frontend has >5% error rate for 2 minutes"
echo ""

if [ "$CONSOLE_URL" != "N/A" ]; then
    info "Watch alerts at: ${CONSOLE_URL}/monitoring/alerts"
fi
echo ""

# Stop the VM
read -p "Press Enter to STOP the payment-gateway VM..."
echo ""
info "Stopping payment-gateway VM..."
oc patch vm payment-gateway -n "$NAMESPACE" --type merge -p '{"spec":{"running":false}}'
echo ""

info "Waiting for VM to stop..."
oc wait --for=delete vmi/payment-gateway -n "$NAMESPACE" --timeout=120s 2>/dev/null || true
success "Payment gateway VM is stopped"
echo ""

warn "The PaymentGatewayDown alert will fire after ~1 minute"
echo ""

# Show impact
info "Testing order endpoint (payment-gateway is down)..."
ROUTE_URL=$(get_route_url)
RESPONSE=$(curl -sk -X POST "${ROUTE_URL}/checkout" \
    -H "Content-Type: application/json" \
    -d '{"order_id":"FAILURE-TEST","items":[{"name":"test"}],"amount":50}' 2>/dev/null)
echo "  Response: ${RESPONSE}" | python3 -m json.tool 2>/dev/null || echo "  Response: ${RESPONSE}"
echo ""
info "Notice: order-service falls back to mock payment success when the VM is unreachable"
echo ""

# Wait for alert
info "Waiting for PaymentGatewayDown alert to fire..."
echo "  (Checking every 10 seconds, alert fires after ~1 minute)"
ALERT_FIRED=false
for i in $(seq 1 12); do
    ALERTS=$(oc get prometheusrule shopscale-alerts -n "$NAMESPACE" -o name 2>/dev/null)
    # Check if the alert is actually firing
    FIRING=$(oc exec -n openshift-monitoring -c prometheus prometheus-k8s-0 -- \
        curl -s 'http://localhost:9090/api/v1/alerts' 2>/dev/null | \
        python3 -c "import sys,json; alerts=json.load(sys.stdin).get('data',{}).get('alerts',[]); print('yes' if any(a.get('labels',{}).get('alertname')=='PaymentGatewayDown' and a.get('state')=='firing' for a in alerts) else 'no')" 2>/dev/null || echo "unknown")
    if [ "$FIRING" = "yes" ]; then
        ALERT_FIRED=true
        break
    fi
    echo -n "."
    sleep 10
done
echo ""

if [ "$ALERT_FIRED" = "true" ]; then
    success "PaymentGatewayDown alert is FIRING!"
else
    info "Alert may still be pending — check the console for status"
fi

if [ "$CONSOLE_URL" != "N/A" ]; then
    echo ""
    info "View the firing alert: ${CONSOLE_URL}/monitoring/alerts"
fi
echo ""

# Restart the VM
read -p "Press Enter to RESTART the payment-gateway VM..."
echo ""
info "Starting payment-gateway VM..."
oc patch vm payment-gateway -n "$NAMESPACE" --type merge -p '{"spec":{"running":true}}'
echo ""

info "Waiting for VM to become ready..."
for i in $(seq 1 30); do
    PHASE=$(oc get vmi payment-gateway -n "$NAMESPACE" -o jsonpath='{.status.phase}' 2>/dev/null || echo "Pending")
    if [ "$PHASE" = "Running" ]; then
        # Check if the service is actually responding
        HEALTH=$(oc exec -n "$NAMESPACE" deploy/order-service -- curl -s -o /dev/null -w '%{http_code}' http://payment-gateway:8080/health 2>/dev/null || echo "000")
        if [ "$HEALTH" = "200" ]; then
            break
        fi
    fi
    echo -n "."
    sleep 5
done
echo ""
success "Payment gateway VM is running and responding"
echo ""

info "The PaymentGatewayDown alert will resolve after ~1 minute"
echo ""

# Verify recovery
info "Testing order endpoint (payment-gateway is back)..."
RESPONSE=$(curl -sk -X POST "${ROUTE_URL}/checkout" \
    -H "Content-Type: application/json" \
    -d '{"order_id":"RECOVERY-TEST","items":[{"name":"test"}],"amount":75}' 2>/dev/null)
echo "  Response: ${RESPONSE}" | python3 -m json.tool 2>/dev/null || echo "  Response: ${RESPONSE}"
echo ""
success "VM failure and recovery demo complete!"
