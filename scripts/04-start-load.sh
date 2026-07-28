#!/bin/bash
# ShopScale Demo - Act 3: Traffic Surge - HPA to the Rescue
source "$(dirname "$0")/common.sh"

section "Act 3: Traffic Surge -- HPA to the Rescue"

USERS=${1:-100}
SPAWN_RATE=${2:-5}
PROFILE=${3:-ramp}

info "Load config: ${USERS} users, spawn rate ${SPAWN_RATE}/s, profile: ${PROFILE}"

# Enable HPAs (remove demo-start caps)
info "Enabling HPAs..."
oc patch hpa web-frontend-v1 -n "$NAMESPACE" --type='merge' -p '{"spec":{"maxReplicas":5}}'
oc patch hpa product-catalog -n "$NAMESPACE" --type='merge' -p '{"spec":{"maxReplicas":8}}'
oc patch hpa order-service -n "$NAMESPACE" --type='merge' -p '{"spec":{"maxReplicas":5}}'
success "HPAs enabled"

# Start load
info "Configuring load generator..."
oc patch configmap loadgen-config -n "$NAMESPACE" --type='merge' \
    -p "{\"data\":{\"LOCUST_USERS\":\"${USERS}\",\"LOCUST_SPAWN_RATE\":\"${SPAWN_RATE}\",\"LOCUST_PROFILE\":\"${PROFILE}\"}}"
oc scale deployment load-generator -n "$NAMESPACE" --replicas=1
oc rollout restart deployment load-generator -n "$NAMESPACE"
success "Load generator started"

echo ""
info "Monitoring HPAs (Ctrl+C to stop)..."
echo ""

while true; do
    echo -e "\n$(date '+%H:%M:%S') ─────────────────────────"
    oc get hpa -n "$NAMESPACE" 2>/dev/null || true
    echo ""
    oc get pods -n "$NAMESPACE" --no-headers 2>/dev/null \
        | awk '{print $1}' | sed 's/-[a-z0-9]*-[a-z0-9]*$//' | sort | uniq -c | sort -rn \
        || true
    sleep 10
done
