#!/bin/bash
# ShopScale Demo - Act 2: HPA Capacity Analysis
# Interactive guided flow showing how HPA scaling patterns reveal workload characteristics.
source "$(dirname "$0")/common.sh"

PROFILE_ONLY=""
SKIP_PAUSE=false

while [[ $# -gt 0 ]]; do
    case $1 in
        --profile) PROFILE_ONLY="$2"; shift 2 ;;
        --skip-pause) SKIP_PAUSE=true; shift ;;
        *) shift ;;
    esac
done

pause_for_presenter() {
    if [ "$SKIP_PAUSE" = false ]; then
        echo ""
        read -p "  Press Enter to continue..."
        echo ""
    fi
}

section "Act 2: HPA Capacity Analysis"

ROUTE_URL=$(get_route_url)

info "Dashboard URL: ${ROUTE_URL}/dashboard/analysis"
echo ""
echo "  Open the Scaling Analysis tab in your browser now."
echo "  The charts will populate as we run traffic profiles."
pause_for_presenter

# Enable HPAs (remove demo-start caps)
info "Enabling HPAs..."
oc patch hpa web-frontend-v1 -n "$NAMESPACE" --type='merge' -p '{"spec":{"maxReplicas":5}}'
oc patch hpa product-catalog -n "$NAMESPACE" --type='merge' -p '{"spec":{"maxReplicas":8}}'
oc patch hpa order-service -n "$NAMESPACE" --type='merge' -p '{"spec":{"maxReplicas":5}}'
success "HPAs enabled (maxReplicas uncapped)"
echo ""

run_profile() {
    local profile=$1
    local users=${2:-100}
    local duration=$3
    local description=$4

    section "Profile: ${profile} (${users} users, ~${duration})"
    echo "  $description"
    echo ""

    info "Starting ${profile} profile..."
    oc patch configmap loadgen-config -n "$NAMESPACE" --type='merge' \
        -p "{\"data\":{\"LOCUST_USERS\":\"${users}\",\"LOCUST_PROFILE\":\"${profile}\"}}"
    oc scale deployment load-generator -n "$NAMESPACE" --replicas=1
    oc rollout restart deployment load-generator -n "$NAMESPACE"
    success "Load generator running with ${profile} profile"
    echo ""
}

show_hpa_status() {
    info "Current HPA Status:"
    oc get hpa -n "$NAMESPACE" 2>/dev/null || true
    echo ""
}

# ── STEP PROFILE ──────────────────────────────────────────
if [ -z "$PROFILE_ONLY" ] || [ "$PROFILE_ONLY" = "step" ]; then
    run_profile "step" 100 "8 min" \
        "Clean staircase: 25% → 50% → 75% → 100% of target users.
  Each step holds for 2 minutes. Watch the HPA react at each threshold."

    info "Step 1/4: 25 users — below scaling threshold"
    echo "  Watch: CPU stays under 50%. No scaling yet."
    sleep 120
    show_hpa_status

    info "Step 2/4: 50 users — approaching threshold"
    echo "  Watch: CPU crosses 50%. The HPA should start scaling web-frontend and product-catalog."
    sleep 120
    show_hpa_status

    info "Step 3/4: 75 users — sustained load"
    echo "  Watch: Additional replicas come online. Check order-service memory utilization."
    sleep 120
    show_hpa_status

    info "Step 4/4: 100 users — full load"
    echo "  Watch: All HPAs at or near their scaling targets."
    sleep 120
    show_hpa_status

    echo ""
    success "Step profile complete."
    echo ""
    echo "  Key observations:"
    echo "    - At which step did each HPA first scale?"
    echo "    - How long between threshold crossing and replica creation?"
    echo "    - Did order-service (memory-based) scale differently than web-frontend (CPU-based)?"
    pause_for_presenter

    if [ "$PROFILE_ONLY" = "step" ]; then
        info "Stopping load..."
        oc scale deployment load-generator -n "$NAMESPACE" --replicas=0
        exit 0
    fi
fi

# ── SPIKE PROFILE ─────────────────────────────────────────
if [ -z "$PROFILE_ONLY" ] || [ "$PROFILE_ONLY" = "spike" ]; then
    run_profile "spike" 100 "5 min" \
        "Sudden traffic surge: 100% users → hold 120s → drop to 10% → hold 60s → repeat.
  Watch time-to-first-scale and the scale-down stabilization window."

    info "Spike: Traffic surge in progress..."
    echo "  Watch: How fast does the HPA react to the sudden increase?"
    sleep 120
    show_hpa_status

    info "Spike: Traffic dropping to 10%..."
    echo "  Watch: Scale-down stabilization window (60s). Pods stay up to avoid flapping."
    sleep 60
    show_hpa_status

    info "Spike: Next surge..."
    sleep 120
    show_hpa_status

    echo ""
    success "Spike profile complete."
    echo ""
    echo "  Key observations:"
    echo "    - Time-to-first-scale: how fast did pods appear after the surge?"
    echo "    - Over-provisioning window: pods stayed up during the 60s cooldown"
    echo "    - The cost of that window vs. the cost of re-creating pods"
    pause_for_presenter

    if [ "$PROFILE_ONLY" = "spike" ]; then
        info "Stopping load..."
        oc scale deployment load-generator -n "$NAMESPACE" --replicas=0
        exit 0
    fi
fi

# ── WAVE PROFILE ──────────────────────────────────────────
if [ -z "$PROFILE_ONLY" ] || [ "$PROFILE_ONLY" = "wave" ]; then
    run_profile "wave" 100 "5 min" \
        "Sinusoidal oscillation: 20% ↔ 100% of target users on a 3-minute cycle.
  Tests whether the HPA chases the signal or stabilizes."

    info "Wave: Oscillating traffic..."
    echo "  Watch: Does the HPA try to track every oscillation, or does it stabilize?"
    sleep 180
    show_hpa_status

    sleep 120
    show_hpa_status

    echo ""
    success "Wave profile complete."
    echo ""
    echo "  Key observations:"
    echo "    - Did the HPA 'flap' (scale up/down repeatedly)?"
    echo "    - The stabilization window prevents reactive scale-down"
    echo "    - Wave traffic reveals whether your stabilization windows are tuned correctly"
    pause_for_presenter

    if [ "$PROFILE_ONLY" = "wave" ]; then
        info "Stopping load..."
        oc scale deployment load-generator -n "$NAMESPACE" --replicas=0
        exit 0
    fi
fi

# ── WRAP UP ───────────────────────────────────────────────
section "Capacity Analysis Complete"

info "Stopping load generator..."
oc scale deployment load-generator -n "$NAMESPACE" --replicas=0

echo ""
echo "  For deeper historical analysis, open the Grafana dashboard:"
echo "    OCP Console → Observe → Dashboards → 'ShopScale - HPA Capacity Analysis'"
echo ""
echo "  The Grafana dashboard shows the same data using platform-built tools."
echo "  Your teams can build these dashboards for their own workloads —"
echo "  no additional tooling required."
echo ""

show_hpa_status

echo ""
echo "  Next steps:"
echo "    ./scripts/06-observe.sh             # Observability deep dive"
echo "    ./scripts/05-optional-vpa.sh        # VPA right-sizing demo"
echo "    ./scripts/05-optional-ab-test.sh    # A/B testing demo"
echo "    ./scripts/05-optional-vm-tracing.sh # VM tracing demo"
