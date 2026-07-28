#!/bin/bash
# ShopScale Demo - Act 2: VPA Tells the Truth
source "$(dirname "$0")/common.sh"

section "Act 2: VPA Tells the Truth"

# Show current undersized resources
info "Current cart-service resource requests (intentionally undersized):"
oc get deployment cart-service -n "$NAMESPACE" -o jsonpath='{.spec.template.spec.containers[0].resources}' | python3 -m json.tool
echo ""

# Start light load if not running
LOAD_REPLICAS=$(oc get deployment load-generator -n "$NAMESPACE" -o jsonpath='{.spec.replicas}')
if [ "$LOAD_REPLICAS" = "0" ]; then
    info "Starting light load (10 users)..."
    oc patch configmap loadgen-config -n "$NAMESPACE" --type='merge' -p '{"data":{"LOCUST_USERS":"10","LOCUST_SPAWN_RATE":"2"}}'
    oc scale deployment load-generator -n "$NAMESPACE" --replicas=1
    oc rollout restart deployment load-generator -n "$NAMESPACE"
    sleep 5
fi

info "Waiting for VPA recommendations (this may take 1-2 minutes)..."
for i in $(seq 1 12); do
    VPA_REC=$(oc get vpa cart-service -n "$NAMESPACE" -o jsonpath='{.status.recommendation.containerRecommendations[0].target}' 2>/dev/null)
    if [ -n "$VPA_REC" ] && [ "$VPA_REC" != "{}" ]; then
        success "VPA Recommendations received!"
        echo ""
        info "VPA recommends:"
        echo "$VPA_REC" | python3 -m json.tool
        echo ""
        info "Compare with current requests: cpu=10m, memory=32Mi"
        break
    fi
    echo -n "."
    sleep 10
done

echo ""
read -p "Press Enter to switch VPA to Auto mode (pods will restart with right-sized resources)..."

info "Switching VPA to Auto mode..."
oc patch vpa cart-service -n "$NAMESPACE" --type='merge' -p '{"spec":{"updatePolicy":{"updateMode":"Auto"}}}'
success "VPA set to Auto mode. Cart-service pods will restart with recommended resources."

sleep 5
info "Updated cart-service pod resources:"
oc get pods -n "$NAMESPACE" -l app=cart-service -o jsonpath='{range .items[*]}{.metadata.name}: cpu={.spec.containers[0].resources.requests.cpu}, memory={.spec.containers[0].resources.requests.memory}{"\n"}{end}'
