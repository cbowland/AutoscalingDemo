#!/bin/bash
# ShopScale Demo - VM Tracing: Traces Across the Container-to-VM Boundary
source "$(dirname "$0")/common.sh"

section "Distributed Tracing Across the VM Boundary"

CONSOLE_URL=$(oc whoami --show-console 2>/dev/null || echo "N/A")
ROUTE_URL=$(get_route_url)

# Verify payment-gateway VM is running
info "Checking payment-gateway VM status..."
VM_STATUS=$(oc get vmi payment-gateway -n "$NAMESPACE" -o jsonpath='{.status.phase}' 2>/dev/null || echo "NotFound")
if [ "$VM_STATUS" != "Running" ]; then
    error "Payment gateway VM is not running (status: ${VM_STATUS})"
    echo "  Start it with: oc patch vm payment-gateway -n $NAMESPACE --type merge -p '{\"spec\":{\"running\":true}}'"
    exit 1
fi
success "Payment gateway VM is running"
echo ""

# Generate a traced request through the full chain
info "Sending a checkout request through the full service chain..."
echo "  web-frontend -> order-service -> payment-gateway (VM)"
echo ""

CHECKOUT_RESPONSE=$(curl -sk -X POST "${ROUTE_URL}/checkout" \
    -H "Content-Type: application/json" \
    -d '{"order_id":"TRACE-DEMO-001","items":[{"name":"demo-item","quantity":1}],"amount":99.99}' 2>/dev/null)

if [ $? -eq 0 ] && [ -n "$CHECKOUT_RESPONSE" ]; then
    success "Request completed!"
    echo "  Response: ${CHECKOUT_RESPONSE}" | python3 -m json.tool 2>/dev/null || echo "  Response: ${CHECKOUT_RESPONSE}"
else
    warn "Request failed — the trace may still be partially recorded"
fi
echo ""

# Show where to find the trace
section "Finding the Trace"

info "The request generated spans across three services:"
echo "  1. web-frontend     (container)  — /checkout endpoint"
echo "  2. order-service     (container)  — process_order + call_payment_gateway"
echo "  3. payment-gateway   (KubeVirt VM) — process_payment_legacy"
echo ""

if [ "$CONSOLE_URL" != "N/A" ]; then
    info "View traces in the OpenShift Console:"
    echo "  ${CONSOLE_URL}/observe/traces"
    echo ""
    info "Search tips:"
    echo "  - Filter by service: payment-gateway"
    echo "  - Look for traces with 3+ spans"
    echo "  - The payment-gateway span shows processing inside the VM"
    echo "  - Notice the traceparent header propagated across the container-to-VM boundary"
else
    echo "  Navigate to: OpenShift Console > Observe > Traces"
fi
echo ""

info "You can also query Tempo via the gateway (requires a bearer token):"
echo "  TOKEN=\$(oc create token otel-collector -n $NAMESPACE)"
echo "  oc run trace-query -n $NAMESPACE --rm -i --restart=Never --image=registry.access.redhat.com/ubi9/ubi-minimal:latest -- \\"
echo "    curl -sk 'https://tempo-tempo-shopscale-gateway:8080/api/traces/v1/shopscale/tempo/api/search?tags=service.name%3Dpayment-gateway' \\"
echo "    -H \"Authorization: Bearer \$TOKEN\""
echo ""

# Send a few more to create a richer trace history
info "Sending 5 more requests to build trace history..."
for i in $(seq 1 5); do
    curl -sk -X POST "${ROUTE_URL}/checkout" \
        -H "Content-Type: application/json" \
        -d "{\"order_id\":\"TRACE-DEMO-$(printf '%03d' $((i+1)))\",\"items\":[{\"name\":\"item-$i\",\"quantity\":1}],\"amount\":$((RANDOM % 200 + 10))}" \
        > /dev/null 2>&1
    echo -n "."
done
echo ""
success "Trace history populated — look for traces with service.name=payment-gateway"
