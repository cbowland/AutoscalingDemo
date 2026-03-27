#!/bin/bash
# ShopScale Demo - Setup LokiStack and ClusterLogForwarder
# Run this after 00-install-operators.sh once the Loki and Logging operators are ready.
source "$(dirname "$0")/common.sh"

section "Setting Up OpenShift Logging with LokiStack"

# --------------------------------------------------------------------------
# 1. Verify operators are ready
# --------------------------------------------------------------------------
info "Checking Loki Operator..."
LOKI_CSV=$(oc get csv -n openshift-operators-redhat -l operators.coreos.com/loki-operator.openshift-operators-redhat -o jsonpath='{.items[0].status.phase}' 2>/dev/null || echo "NotFound")
if [ "$LOKI_CSV" != "Succeeded" ]; then
    error "Loki Operator is not ready (status: ${LOKI_CSV}). Run 00-install-operators.sh first."
    exit 1
fi
success "Loki Operator is ready"

info "Checking OpenShift Logging Operator..."
LOGGING_CSV=$(oc get csv -n openshift-logging -l operators.coreos.com/cluster-logging.openshift-logging -o jsonpath='{.items[0].status.phase}' 2>/dev/null || echo "NotFound")
if [ "$LOGGING_CSV" != "Succeeded" ]; then
    error "OpenShift Logging Operator is not ready (status: ${LOGGING_CSV}). Run 00-install-operators.sh first."
    exit 1
fi
success "OpenShift Logging Operator is ready"

# --------------------------------------------------------------------------
# 2. Verify MinIO and S3 secret exist
# --------------------------------------------------------------------------
info "Checking MinIO deployment..."
oc get deployment minio -n openshift-logging &>/dev/null || {
    error "MinIO deployment not found. Run 00-install-operators.sh first."
    exit 1
}
success "MinIO is deployed"

info "Checking logging-loki-s3 secret..."
oc get secret logging-loki-s3 -n openshift-logging &>/dev/null || {
    error "logging-loki-s3 secret not found. Run 00-install-operators.sh first."
    exit 1
}
success "S3 secret exists"

# --------------------------------------------------------------------------
# 3. Create LokiStack
# --------------------------------------------------------------------------
info "Creating LokiStack..."
oc apply -f "${PROJECT_ROOT}/deploy/base/observability/lokistack.yaml"
success "LokiStack created"

# --------------------------------------------------------------------------
# 4. Create ServiceAccount and RBAC for log collector
# --------------------------------------------------------------------------
info "Creating collector ServiceAccount and RBAC..."
oc create serviceaccount collector -n openshift-logging 2>/dev/null || true

oc adm policy add-cluster-role-to-user collect-application-logs \
    -z collector -n openshift-logging 2>/dev/null || true

success "Collector CLO RBAC configured"

# Grant Loki gateway OPA authorization (loki.grafana.com API group)
info "Creating Loki gateway RBAC for collector..."
oc apply -f "${PROJECT_ROOT}/deploy/base/observability/collector-loki-rbac.yaml"
success "Loki gateway RBAC configured"

# --------------------------------------------------------------------------
# 5. Create ClusterLogForwarder
# --------------------------------------------------------------------------
info "Creating ClusterLogForwarder..."
oc apply -f "${PROJECT_ROOT}/deploy/base/observability/clusterlogforwarder.yaml"
success "ClusterLogForwarder created"

# --------------------------------------------------------------------------
# 6. Wait for LokiStack to be ready
# --------------------------------------------------------------------------
info "Waiting for LokiStack to be ready (this may take a few minutes)..."
RETRIES=30
for i in $(seq 1 $RETRIES); do
    STATUS=$(oc get lokistack logging-loki -n openshift-logging -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}' 2>/dev/null || echo "Unknown")
    if [ "$STATUS" = "True" ]; then
        success "LokiStack is ready"
        break
    fi
    if [ "$i" = "$RETRIES" ]; then
        warn "LokiStack is not ready yet. Check status with:"
        echo "  oc get lokistack logging-loki -n openshift-logging -o yaml"
        echo ""
        warn "Common issues:"
        echo "  - StorageClass 'gp3-csi' may not exist. List available:"
        echo "    oc get sc"
        echo "  - Update lokistack.yaml with the correct storageClassName"
    fi
    echo -n "."
    sleep 10
done

# --------------------------------------------------------------------------
# 7. Apply UIPlugin for logging console integration
# --------------------------------------------------------------------------
info "Creating logging UIPlugin..."
oc apply -f "${PROJECT_ROOT}/observability/console-plugins/logging.yaml"
success "Logging UIPlugin created"

# --------------------------------------------------------------------------
# Done
# --------------------------------------------------------------------------
section "Logging Setup Complete"

echo "LokiStack and ClusterLogForwarder have been deployed."
echo ""
echo "View logs in the OpenShift Console:"
echo "  Observe > Logs"
echo ""
echo "Filter ShopScale application logs with:"
echo '  { kubernetes_namespace_name="shopscale" }'
echo ""
echo "Monitor status:"
echo "  oc get lokistack -n openshift-logging"
echo "  oc get clusterlogforwarder -n openshift-logging"
echo "  oc get pods -n openshift-logging"
