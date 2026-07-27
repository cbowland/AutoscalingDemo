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
# 3. Detect a suitable StorageClass
# --------------------------------------------------------------------------
info "Detecting StorageClass..."

STORAGE_CLASS=""

# Preferred StorageClasses in priority order (block storage for Loki RWO PVCs)
PREFERRED_CLASSES=(
    "gp3-csi"
    "gp2-csi"
    "managed-csi"
    "thin-csi"
    "standard-csi"
)

AVAILABLE_CLASSES=$(oc get sc -o jsonpath='{.items[*].metadata.name}' 2>/dev/null)

# Try preferred classes first
for candidate in "${PREFERRED_CLASSES[@]}"; do
    for available in $AVAILABLE_CLASSES; do
        if [ "$candidate" = "$available" ]; then
            STORAGE_CLASS="$candidate"
            break 2
        fi
    done
done

# Fall back to the cluster default StorageClass
if [ -z "$STORAGE_CLASS" ]; then
    STORAGE_CLASS=$(oc get sc -o jsonpath='{.items[?(@.metadata.annotations.storageclass\.kubernetes\.io/is-default-class=="true")].metadata.name}' 2>/dev/null | awk '{print $1}')
fi

# Fall back to any RBD/Ceph class
if [ -z "$STORAGE_CLASS" ]; then
    STORAGE_CLASS=$(echo "$AVAILABLE_CLASSES" | tr ' ' '\n' | grep -E 'rbd|ceph|block' | head -1)
fi

# Last resort: first available class
if [ -z "$STORAGE_CLASS" ]; then
    STORAGE_CLASS=$(echo "$AVAILABLE_CLASSES" | awk '{print $1}')
fi

if [ -z "$STORAGE_CLASS" ]; then
    error "No StorageClass found on this cluster. Cannot create LokiStack."
    exit 1
fi

success "Using StorageClass: ${STORAGE_CLASS}"

# --------------------------------------------------------------------------
# 4. Create LokiStack
# --------------------------------------------------------------------------
info "Creating LokiStack..."
sed "s/__STORAGE_CLASS__/${STORAGE_CLASS}/g" "${PROJECT_ROOT}/deploy/base/observability/lokistack.yaml" | oc apply -f -
success "LokiStack created"

# --------------------------------------------------------------------------
# 5. Create ServiceAccount and RBAC for log collector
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
# 6. Create ClusterLogForwarder
# --------------------------------------------------------------------------
info "Creating ClusterLogForwarder..."
oc apply -f "${PROJECT_ROOT}/deploy/base/observability/clusterlogforwarder.yaml"
success "ClusterLogForwarder created"

# Wait for the collector-metrics serving cert secret (auto-created by the
# service-serving-cert-signer once the Logging operator reconciles the
# collector metrics Service)
info "Waiting for collector-metrics secret..."
for i in $(seq 1 30); do
    if oc get secret collector-metrics -n openshift-logging &>/dev/null; then
        success "collector-metrics secret is available"
        break
    fi
    if [ "$i" = "30" ]; then
        warn "collector-metrics secret not yet available. Collector pods may restart until it appears."
    fi
    echo -n "."
    sleep 5
done

# --------------------------------------------------------------------------
# 7. Wait for LokiStack to be ready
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
        echo "  - StorageClass '${STORAGE_CLASS}' may not support RWO volumes. List available:"
        echo "    oc get sc"
        echo "  - MinIO may not be running: oc get pods -n openshift-logging -l app=minio"
        echo "  - Check LokiStack component pods: oc get pods -n openshift-logging -l app.kubernetes.io/instance=logging-loki"
    fi
    echo -n "."
    sleep 10
done

# --------------------------------------------------------------------------
# 8. Apply UIPlugin for logging console integration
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
