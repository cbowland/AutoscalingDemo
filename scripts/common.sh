#!/bin/bash
# ShopScale Demo - Common Variables and Functions

set -euo pipefail

# Resolve paths
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

# Determine cluster config: CLUSTER env var points to a cluster overlay directory
export CLUSTER="${CLUSTER:-example}"
CLUSTER_DIR="${PROJECT_ROOT}/deploy/overlays/clusters/${CLUSTER}"
CLUSTER_ENV="${CLUSTER_DIR}/cluster.env"

if [ -f "$CLUSTER_ENV" ]; then
    source "$CLUSTER_ENV"
fi

export NAMESPACE="${NAMESPACE:-shopscale}"
export REGISTRY="${REGISTRY:-image-registry.openshift-image-registry.svc:5000}"
export REGISTRY_EXTERNAL="${REGISTRY_EXTERNAL:-$(oc get route default-route -n openshift-image-registry -o jsonpath='{.spec.host}' 2>/dev/null || echo 'default-route-openshift-image-registry.apps.example.com')}"
export APPS="web-frontend product-catalog cart-service order-service load-generator"
export ROUTE_HOST=""
export CLUSTER_DIR

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

info()    { echo -e "${BLUE}[INFO]${NC} $*"; }
success() { echo -e "${GREEN}[OK]${NC} $*"; }
warn()    { echo -e "${YELLOW}[WARN]${NC} $*"; }
error()   { echo -e "${RED}[ERROR]${NC} $*"; }

wait_for_pods() {
    local label=$1
    local timeout=${2:-120}
    info "Waiting for pods with label '$label' to be ready (timeout: ${timeout}s)..."
    oc wait --for=condition=ready pod -l "$label" -n "$NAMESPACE" --timeout="${timeout}s" 2>/dev/null || {
        warn "Timeout waiting for pods with label '$label'"
        return 1
    }
    success "Pods with label '$label' are ready"
}

get_route_url() {
    ROUTE_HOST=$(oc get route shopscale -n "$NAMESPACE" -o jsonpath='{.spec.host}' 2>/dev/null)
    echo "https://${ROUTE_HOST}"
}

section() {
    echo ""
    echo -e "${BLUE}════════════════════════════════════════════════════════════${NC}"
    echo -e "${BLUE}  $*${NC}"
    echo -e "${BLUE}════════════════════════════════════════════════════════════${NC}"
    echo ""
}
