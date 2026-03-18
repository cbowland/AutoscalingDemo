#!/bin/bash
# ShopScale Demo - Build and Push Images
source "$(dirname "$0")/common.sh"

section "Building and Pushing ShopScale Images"

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"

# Login to OpenShift registry
info "Logging into OpenShift registry..."
oc registry login --skip-check

REGISTRY_URL="${REGISTRY_EXTERNAL}"
info "Using registry: ${REGISTRY_URL}"

# Ensure namespace exists for image streams
oc get namespace "$NAMESPACE" &>/dev/null || oc create namespace "$NAMESPACE"

for APP in $APPS; do
    section "Building ${APP}"
    APP_DIR="${PROJECT_ROOT}/apps/${APP}"

    if [ ! -f "${APP_DIR}/Containerfile" ]; then
        warn "No Containerfile found for ${APP}, skipping"
        continue
    fi

    info "Building ${APP}..."
    podman build --platform linux/amd64 -t "${REGISTRY_URL}/${NAMESPACE}/${APP}:latest" "${APP_DIR}"

    info "Pushing ${APP}..."
    podman push "${REGISTRY_URL}/${NAMESPACE}/${APP}:latest" --tls-verify=false

    success "${APP} built and pushed"
done

success "All images built and pushed!"
