#!/bin/bash
# ShopScale Demo - Full Teardown
# Removes the application, observability infrastructure, and all operators.
# After running this, you can start fresh with 00-install-operators.sh.
source "$(dirname "$0")/common.sh"

section "ShopScale Full Teardown"

echo "This will remove:"
echo "  - shopscale namespace (app + VM)"
echo "  - LokiStack, ClusterLogForwarder, MinIO"
echo "  - TempoStack, OTel Collector"
echo "  - Console UIPlugins"
echo "  - All 7 operators and their namespaces"
echo ""
read -p "Are you sure? (y/N) " CONFIRM
if [[ "$CONFIRM" != [yY] ]]; then
    info "Teardown cancelled."
    exit 0
fi

# --------------------------------------------------------------------------
# 1. Application layer
# --------------------------------------------------------------------------
section "Removing Application Resources"

info "Stopping load generator..."
oc scale deployment load-generator -n "$NAMESPACE" --replicas=0 2>/dev/null || true

info "Deleting VM..."
oc delete vm payment-gateway -n "$NAMESPACE" --wait=false 2>/dev/null || true

info "Deleting namespace '${NAMESPACE}'..."
oc delete namespace "$NAMESPACE" --timeout=120s 2>/dev/null || true

# --------------------------------------------------------------------------
# 2. Cluster-scoped RBAC from app deployment
# --------------------------------------------------------------------------
section "Removing Cluster-Scoped RBAC"

oc delete clusterrolebinding shopscale-tempostack-traces 2>/dev/null || true
oc delete clusterrole shopscale-tempostack-traces 2>/dev/null || true
oc delete clusterrolebinding shopscale-loki-application-logs 2>/dev/null || true
oc delete clusterrole shopscale-loki-application-logs 2>/dev/null || true

# --------------------------------------------------------------------------
# 3. Console UIPlugins
# --------------------------------------------------------------------------
section "Removing Console UIPlugins"

oc delete uiplugin logging 2>/dev/null || true
oc delete uiplugin distributed-tracing 2>/dev/null || true
oc delete uiplugin dashboards 2>/dev/null || true

# --------------------------------------------------------------------------
# 4. Logging infrastructure
# --------------------------------------------------------------------------
section "Removing Logging Infrastructure"

info "Deleting ClusterLogForwarder..."
oc delete clusterlogforwarder collector -n openshift-logging 2>/dev/null || true

info "Deleting collector RBAC..."
oc delete -f "${PROJECT_ROOT}/deploy/base/observability/collector-loki-rbac.yaml" 2>/dev/null || true
oc adm policy remove-cluster-role-from-user collect-application-logs \
    -z collector -n openshift-logging 2>/dev/null || true
oc delete serviceaccount collector -n openshift-logging 2>/dev/null || true

info "Deleting LokiStack..."
oc delete lokistack logging-loki -n openshift-logging --timeout=120s 2>/dev/null || true

info "Deleting MinIO..."
oc delete job minio-create-buckets -n openshift-logging 2>/dev/null || true
oc delete deployment minio -n openshift-logging 2>/dev/null || true
oc delete service minio -n openshift-logging 2>/dev/null || true
oc delete pvc minio-data -n openshift-logging 2>/dev/null || true
oc delete secret logging-loki-s3 -n openshift-logging 2>/dev/null || true

# --------------------------------------------------------------------------
# 5. OpenShift Virtualization CR
# --------------------------------------------------------------------------
section "Removing OpenShift Virtualization CR"

info "Deleting HyperConverged..."
oc delete hyperconverged kubevirt-hyperconverged -n openshift-cnv --timeout=180s 2>/dev/null || true

# --------------------------------------------------------------------------
# 6. Operator subscriptions
# --------------------------------------------------------------------------
section "Removing Operator Subscriptions"

info "Deleting subscriptions..."
oc delete subscription cluster-logging -n openshift-logging 2>/dev/null || true
oc delete subscription loki-operator -n openshift-operators-redhat 2>/dev/null || true
oc delete subscription tempo-product -n openshift-tempo-operator 2>/dev/null || true
oc delete subscription opentelemetry-product -n openshift-opentelemetry-operator 2>/dev/null || true
oc delete subscription cluster-observability-operator -n openshift-operators 2>/dev/null || true
oc delete subscription kubevirt-hyperconverged -n openshift-cnv 2>/dev/null || true
oc delete subscription vertical-pod-autoscaler -n openshift-vertical-pod-autoscaler 2>/dev/null || true

# --------------------------------------------------------------------------
# 7. ClusterServiceVersions (installed operator versions)
# --------------------------------------------------------------------------
section "Removing Operator CSVs"

info "Deleting CSVs..."
oc get csv -A --no-headers 2>/dev/null \
    | grep -E 'loki|logging|tempo|opentelemetry|observability|kubevirt|verticalpodautoscaler' \
    | while read -r ns name _rest; do
        info "  Deleting CSV ${name} in ${ns}..."
        oc delete csv "$name" -n "$ns" 2>/dev/null || true
    done

# --------------------------------------------------------------------------
# 8. Operator namespaces
# --------------------------------------------------------------------------
section "Removing Operator Namespaces"

info "Deleting operator namespaces (this may take a few minutes)..."
for ns in openshift-tempo-operator openshift-opentelemetry-operator openshift-logging openshift-operators-redhat openshift-cnv openshift-vertical-pod-autoscaler; do
    if oc get namespace "$ns" &>/dev/null; then
        info "  Deleting ${ns}..."
        oc delete namespace "$ns" --timeout=120s 2>/dev/null || warn "${ns} deletion timed out — may still be terminating"
    fi
done

# --------------------------------------------------------------------------
# Done
# --------------------------------------------------------------------------
section "Full Teardown Complete"

echo "All ShopScale resources, observability infrastructure, and operators have been removed."
echo ""
echo "To start over:"
echo "  1. ./scripts/00-install-operators.sh"
echo "  2. Wait for operators: oc get csv -A | grep -E 'kubevirt|vpa|tempo|loki|logging|observability'"
echo "  3. ./scripts/00-prereqs-check.sh"
echo "  4. ./scripts/00-setup-logging.sh"
echo "  5. ./scripts/01-build-images.sh"
echo "  6. ./scripts/02-deploy-base.sh"
