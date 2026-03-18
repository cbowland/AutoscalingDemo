#!/bin/bash
# ShopScale Demo - Deploy using cluster overlay
source "$(dirname "$0")/common.sh"

section "Deploying ShopScale (cluster: ${CLUSTER})"

info "Using cluster overlay: ${CLUSTER_DIR}"

if [ ! -f "${CLUSTER_DIR}/kustomization.yaml" ]; then
    error "Cluster overlay not found: ${CLUSTER_DIR}"
    error "Create one with: cp -r deploy/overlays/clusters/example deploy/overlays/clusters/${CLUSTER}"
    exit 1
fi

# Apply cluster-scoped observability resources (not part of Kustomize tree)
info "Applying logging configs (openshift-logging namespace)..."
oc apply -f "${PROJECT_ROOT}/observability/logging/" 2>/dev/null || warn "Logging setup may need the Loki operator installed first"

info "Applying Cluster Observability Operator UI plugins..."
oc apply -f "${PROJECT_ROOT}/observability/console-plugins/" 2>/dev/null || warn "UIPlugins may need the Cluster Observability Operator installed first"

# Apply cluster overlay (includes base + stage + observability)
info "Applying cluster overlay..."
oc apply -k "${CLUSTER_DIR}"

# Wait for deployments
info "Waiting for deployments to roll out..."
for APP in $APPS; do
    if [ "$APP" = "web-frontend" ]; then
        wait_for_pods "app=web-frontend,version=v1" 120 || true
        wait_for_pods "app=web-frontend,version=v2" 120 || true
        continue
    fi
    if [ "$APP" = "load-generator" ]; then
        continue  # Starts at 0 replicas
    fi
    wait_for_pods "app=$APP" 120 || true
done

# Wait for VM
info "Waiting for payment-gateway VM..."
oc wait --for=condition=Ready vm/payment-gateway -n "$NAMESPACE" --timeout=300s 2>/dev/null || warn "VM may take several minutes to boot"

# Show status
section "Deployment Status"
oc get pods -n "$NAMESPACE"
echo ""
oc get vm -n "$NAMESPACE" 2>/dev/null || true
echo ""
oc get route -n "$NAMESPACE"
echo ""
oc get hpa -n "$NAMESPACE"
echo ""
oc get vpa -n "$NAMESPACE" 2>/dev/null || true

ROUTE_URL=$(get_route_url)
success "ShopScale deployed! Open: ${ROUTE_URL}"
