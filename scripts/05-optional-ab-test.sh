#!/bin/bash
# ShopScale Demo - Act 5: A/B Testing at the Platform Layer
source "$(dirname "$0")/common.sh"

section "Act 5: A/B Testing at the Platform Layer"

ROUTE_URL=$(get_route_url)

info "Current route weights:"
oc get route shopscale -n "$NAMESPACE" -o jsonpath='  v1: {.spec.to.weight}%{"\n"}  v2: {.spec.alternateBackends[0].weight}%{"\n"}'
echo ""
info "Route URL: ${ROUTE_URL}"
echo ""

show_weights() {
    echo ""
    info "Testing traffic split (10 requests)..."
    V1=0; V2=0
    for i in $(seq 1 10); do
        BODY=$(curl -sk --no-keepalive -b "" "${ROUTE_URL}" 2>/dev/null)
        if echo "$BODY" | grep -q "v1"; then
            ((V1++))
        elif echo "$BODY" | grep -q "v2"; then
            ((V2++))
        fi
    done
    info "Results: v1=${V1}/10, v2=${V2}/10"
}

show_weights

echo ""
read -p "Press Enter to shift to 50/50..."
info "Setting 50/50 split..."
oc set route-backends shopscale -n "$NAMESPACE" web-frontend-v1=50 web-frontend-v2=50
show_weights

echo ""
read -p "Press Enter to shift to 0/100 (full v2)..."
info "Setting 0/100 split (all traffic to v2)..."
oc set route-backends shopscale -n "$NAMESPACE" web-frontend-v1=0 web-frontend-v2=100
show_weights

echo ""
read -p "Press Enter to restore 80/20..."
info "Restoring 80/20 split..."
oc set route-backends shopscale -n "$NAMESPACE" web-frontend-v1=80 web-frontend-v2=20
show_weights

success "A/B testing demo complete!"
