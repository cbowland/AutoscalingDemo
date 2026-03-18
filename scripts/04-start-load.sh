#!/bin/bash
# ShopScale Demo - Act 3: Traffic Surge - HPA to the Rescue
source "$(dirname "$0")/common.sh"

section "Act 3: Traffic Surge — HPA to the Rescue"

USERS=${1:-100}
SPAWN_RATE=${2:-5}

info "Ramping load to ${USERS} users (spawn rate: ${SPAWN_RATE}/s)..."

# Enable HPAs (remove max=1 constraint)
info "Enabling HPAs..."
oc patch hpa web-frontend-v1 -n "$NAMESPACE" --type='merge' -p '{"spec":{"maxReplicas":5}}'
oc patch hpa product-catalog -n "$NAMESPACE" --type='merge' -p '{"spec":{"maxReplicas":8}}'
oc patch hpa order-service -n "$NAMESPACE" --type='merge' -p '{"spec":{"maxReplicas":5}}'

# Update load generator config and scale up
oc patch configmap loadgen-config -n "$NAMESPACE" --type='merge' -p "{\"data\":{\"LOCUST_USERS\":\"${USERS}\",\"LOCUST_SPAWN_RATE\":\"${SPAWN_RATE}\"}}"
oc scale deployment load-generator -n "$NAMESPACE" --replicas=1
oc rollout restart deployment load-generator -n "$NAMESPACE"

success "Load generator started with ${USERS} users"
echo ""

info "Watching HPA status (Ctrl+C to stop)..."
echo ""

while true; do
    echo -e "\n$(date '+%H:%M:%S') — HPA Status:"
    oc get hpa -n "$NAMESPACE" 2>/dev/null | head -20
    echo ""
    echo "Pod count:"
    oc get pods -n "$NAMESPACE" --no-headers | awk '{print $1}' | sed 's/-[a-z0-9]*-[a-z0-9]*$//' | sort | uniq -c | sort -rn
    sleep 10
done
