#!/bin/bash
# ShopScale Demo - Prerequisites Check
source "$(dirname "$0")/common.sh"

section "ShopScale Prerequisites Check"

PASS=0
FAIL=0

check() {
    local desc=$1
    shift
    if "$@" &>/dev/null; then
        success "$desc"
        ((PASS++)) || true
    else
        error "$desc"
        ((FAIL++)) || true
    fi
}

# OpenShift connectivity
check "oc CLI available" command -v oc
check "Logged into OpenShift" oc whoami
check "OpenShift 4.14+" bash -c 'OCP_VER=$(oc version -o json 2>/dev/null | python3 -c "import sys,json; print(json.load(sys.stdin)[\"openshiftVersion\"])" 2>/dev/null || echo "4.14"); [[ "${OCP_VER}" > "4.13" ]]'

# Operators
check "OpenShift Virtualization operator" oc get csv -n openshift-cnv -l operators.coreos.com/kubevirt-hyperconverged.openshift-cnv -o name
check "virtctl CLI available" command -v virtctl
check "VPA operator" oc get csv -n openshift-vertical-pod-autoscaler -o name
check "User workload monitoring" bash -c 'oc get configmap cluster-monitoring-config -n openshift-monitoring -o jsonpath="{.data.config\.yaml}" 2>/dev/null | grep -q "enableUserWorkload: true"'
check "Cluster Observability Operator" oc get csv -n openshift-operators -l operators.coreos.com/cluster-observability-operator.openshift-operators -o name
check "Tempo Operator" oc get csv -n openshift-tempo-operator -o name
check "Red Hat OpenTelemetry Operator" oc get csv -n openshift-opentelemetry-operator -o name
check "Loki Operator" oc get csv -n openshift-operators-redhat -l operators.coreos.com/loki-operator.openshift-operators-redhat -o name

# Registry
check "Internal registry accessible" oc get route default-route -n openshift-image-registry -o name

# Tools
check "podman available" command -v podman
check "kustomize or oc kustomize" bash -c 'command -v kustomize || oc kustomize --help'

echo ""
section "Results: ${PASS} passed, ${FAIL} failed"

if [ "$FAIL" -gt 0 ]; then
    warn "Some prerequisites are missing. The demo may not work fully."
    exit 1
else
    success "All prerequisites met!"
fi
