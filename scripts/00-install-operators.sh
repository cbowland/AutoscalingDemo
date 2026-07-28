#!/bin/bash
# ShopScale Demo - Install Required Operators
# Installs all OpenShift operators needed for the demo.
# Run this once on a fresh cluster, then wait for operators to install
# before running 00-prereqs-check.sh.
source "$(dirname "$0")/common.sh"

ensure_operatorgroup() {
    local ns=$1
    local yaml=$2
    local og_count
    og_count=$(oc get operatorgroup -n "$ns" --no-headers 2>/dev/null | wc -l | tr -d ' ')
    if [ "$og_count" = "0" ]; then
        echo "$yaml" | oc apply -f -
    else
        info "OperatorGroup already exists in ${ns}, skipping creation"
    fi
}

section "Installing Required Operators"

# --------------------------------------------------------------------------
# 1. OpenShift Virtualization
# --------------------------------------------------------------------------
info "Installing OpenShift Virtualization operator..."
oc create namespace openshift-cnv 2>/dev/null || true
ensure_operatorgroup openshift-cnv '
apiVersion: operators.coreos.com/v1
kind: OperatorGroup
metadata:
  name: openshift-cnv-og
  namespace: openshift-cnv
spec:
  targetNamespaces:
  - openshift-cnv'
oc apply -f - <<'EOF'
apiVersion: operators.coreos.com/v1alpha1
kind: Subscription
metadata:
  name: kubevirt-hyperconverged
  namespace: openshift-cnv
spec:
  channel: stable
  installPlanApproval: Automatic
  name: kubevirt-hyperconverged
  source: redhat-operators
  sourceNamespace: openshift-marketplace
EOF

# --------------------------------------------------------------------------
# 2. VerticalPodAutoscaler
# --------------------------------------------------------------------------
info "Installing VerticalPodAutoscaler operator..."
oc create namespace openshift-vertical-pod-autoscaler 2>/dev/null || true
ensure_operatorgroup openshift-vertical-pod-autoscaler '
apiVersion: operators.coreos.com/v1
kind: OperatorGroup
metadata:
  name: vpa-group
  namespace: openshift-vertical-pod-autoscaler
spec:
  targetNamespaces:
  - openshift-vertical-pod-autoscaler'
oc apply -f - <<'EOF'
apiVersion: operators.coreos.com/v1alpha1
kind: Subscription
metadata:
  name: vertical-pod-autoscaler
  namespace: openshift-vertical-pod-autoscaler
spec:
  channel: stable
  installPlanApproval: Automatic
  name: vertical-pod-autoscaler
  source: redhat-operators
  sourceNamespace: openshift-marketplace
EOF

# --------------------------------------------------------------------------
# 3. Tempo Operator
# --------------------------------------------------------------------------
info "Installing Tempo Operator..."
oc create namespace openshift-tempo-operator 2>/dev/null || true
ensure_operatorgroup openshift-tempo-operator '
apiVersion: operators.coreos.com/v1
kind: OperatorGroup
metadata:
  name: tempo-group
  namespace: openshift-tempo-operator
spec:
  upgradeStrategy: Default'
oc apply -f - <<'EOF'
apiVersion: operators.coreos.com/v1alpha1
kind: Subscription
metadata:
  name: tempo-product
  namespace: openshift-tempo-operator
spec:
  channel: stable
  installPlanApproval: Automatic
  name: tempo-product
  source: redhat-operators
  sourceNamespace: openshift-marketplace
EOF

# --------------------------------------------------------------------------
# 4. Loki Operator
# --------------------------------------------------------------------------
info "Installing Loki Operator..."
oc create namespace openshift-operators-redhat 2>/dev/null || true
ensure_operatorgroup openshift-operators-redhat '
apiVersion: operators.coreos.com/v1
kind: OperatorGroup
metadata:
  name: openshift-operators-redhat
  namespace: openshift-operators-redhat
spec: {}'
oc apply -f - <<'EOF'
apiVersion: operators.coreos.com/v1alpha1
kind: Subscription
metadata:
  name: loki-operator
  namespace: openshift-operators-redhat
spec:
  channel: stable-6.6
  installPlanApproval: Automatic
  name: loki-operator
  source: redhat-operators
  sourceNamespace: openshift-marketplace
EOF

# --------------------------------------------------------------------------
# 5. OpenShift Logging (Red Hat)
# --------------------------------------------------------------------------
info "Installing OpenShift Logging operator..."
oc apply -f - <<'EOF'
apiVersion: v1
kind: Namespace
metadata:
  name: openshift-logging
  annotations:
    openshift.io/node-selector: ""
  labels:
    openshift.io/cluster-monitoring: "true"
EOF
ensure_operatorgroup openshift-logging '
apiVersion: operators.coreos.com/v1
kind: OperatorGroup
metadata:
  name: openshift-logging
  namespace: openshift-logging
spec:
  targetNamespaces:
  - openshift-logging'
oc apply -f - <<'EOF'
apiVersion: operators.coreos.com/v1alpha1
kind: Subscription
metadata:
  name: cluster-logging
  namespace: openshift-logging
spec:
  channel: stable-6.6
  installPlanApproval: Automatic
  name: cluster-logging
  source: redhat-operators
  sourceNamespace: openshift-marketplace
EOF

# --------------------------------------------------------------------------
# 6. Red Hat build of OpenTelemetry
# --------------------------------------------------------------------------
info "Installing Red Hat build of OpenTelemetry operator..."
oc create namespace openshift-opentelemetry-operator 2>/dev/null || true
ensure_operatorgroup openshift-opentelemetry-operator '
apiVersion: operators.coreos.com/v1
kind: OperatorGroup
metadata:
  name: opentelemetry-operator
  namespace: openshift-opentelemetry-operator
spec: {}'
oc apply -f - <<'EOF'
apiVersion: operators.coreos.com/v1alpha1
kind: Subscription
metadata:
  name: opentelemetry-product
  namespace: openshift-opentelemetry-operator
spec:
  channel: stable
  installPlanApproval: Automatic
  name: opentelemetry-product
  source: redhat-operators
  sourceNamespace: openshift-marketplace
EOF

# --------------------------------------------------------------------------
# 7. Cluster Observability Operator (COO)
# --------------------------------------------------------------------------
info "Installing Cluster Observability Operator..."
oc apply -f - <<'EOF'
apiVersion: operators.coreos.com/v1alpha1
kind: Subscription
metadata:
  name: cluster-observability-operator
  namespace: openshift-operators
spec:
  channel: stable
  installPlanApproval: Automatic
  name: cluster-observability-operator
  source: redhat-operators
  sourceNamespace: openshift-marketplace
EOF

# --------------------------------------------------------------------------
# 8. Enable User Workload Monitoring
# --------------------------------------------------------------------------
info "Enabling user workload monitoring..."
oc apply -f - <<'EOF'
apiVersion: v1
kind: ConfigMap
metadata:
  name: cluster-monitoring-config
  namespace: openshift-monitoring
data:
  config.yaml: |
    enableUserWorkload: true
EOF

# --------------------------------------------------------------------------
# 9. Expose internal registry (for image push)
# --------------------------------------------------------------------------
info "Exposing internal image registry..."
oc patch configs.imageregistry.operator.openshift.io/cluster --type merge \
  -p '{"spec":{"defaultRoute":true}}' 2>/dev/null || warn "Could not expose registry route (may already be exposed)"

# --------------------------------------------------------------------------
# 10. Deploy MinIO for S3 storage (Loki + Tempo)
# --------------------------------------------------------------------------
info "Deploying MinIO for Loki S3 storage..."
oc apply -f - <<'EOF'
apiVersion: v1
kind: PersistentVolumeClaim
metadata:
  name: minio-data
  namespace: openshift-logging
spec:
  accessModes:
  - ReadWriteOnce
  resources:
    requests:
      storage: 10Gi
---
apiVersion: apps/v1
kind: Deployment
metadata:
  name: minio
  namespace: openshift-logging
  labels:
    app: minio
spec:
  replicas: 1
  selector:
    matchLabels:
      app: minio
  template:
    metadata:
      labels:
        app: minio
    spec:
      containers:
      - name: minio
        image: quay.io/minio/minio:latest
        args:
        - server
        - /data
        - --console-address
        - ":9001"
        env:
        - name: MINIO_ROOT_USER
          value: minioadmin
        - name: MINIO_ROOT_PASSWORD
          value: minioadmin
        ports:
        - containerPort: 9000
          name: s3
        - containerPort: 9001
          name: console
        volumeMounts:
        - name: data
          mountPath: /data
        readinessProbe:
          httpGet:
            path: /minio/health/ready
            port: 9000
          initialDelaySeconds: 5
          periodSeconds: 10
        livenessProbe:
          httpGet:
            path: /minio/health/live
            port: 9000
          initialDelaySeconds: 5
          periodSeconds: 10
      volumes:
      - name: data
        persistentVolumeClaim:
          claimName: minio-data
---
apiVersion: v1
kind: Service
metadata:
  name: minio
  namespace: openshift-logging
  labels:
    app: minio
spec:
  selector:
    app: minio
  ports:
  - port: 9000
    targetPort: 9000
    name: s3
  - port: 9001
    targetPort: 9001
    name: console
EOF

info "Waiting for MinIO to be ready..."
oc wait --for=condition=available deployment/minio -n openshift-logging --timeout=120s 2>/dev/null || warn "MinIO may still be starting"

# Create S3 buckets via a Job using the MinIO client
info "Creating S3 buckets (loki-logs, tempo-traces)..."
oc delete job minio-create-buckets -n openshift-logging 2>/dev/null || true
oc apply -f - <<'EOF'
apiVersion: batch/v1
kind: Job
metadata:
  name: minio-create-buckets
  namespace: openshift-logging
spec:
  backoffLimit: 5
  ttlSecondsAfterFinished: 600
  template:
    spec:
      restartPolicy: Never
      containers:
      - name: mc
        image: quay.io/minio/mc:latest
        env:
        - name: MC_CONFIG_DIR
          value: /tmp/.mc
        command:
        - /bin/sh
        - -c
        - |
          set -e
          mc alias set local http://minio.openshift-logging.svc:9000 minioadmin minioadmin
          mc mb local/loki-logs --ignore-existing
          mc mb local/tempo-traces --ignore-existing
          echo "Buckets created successfully"
          mc ls local/
EOF
oc wait --for=condition=complete job/minio-create-buckets -n openshift-logging --timeout=120s 2>/dev/null \
    && success "S3 buckets created (loki-logs, tempo-traces)" \
    || warn "Bucket creation job may still be running"

# Create the S3 secret for LokiStack
info "Creating logging-loki-s3 secret..."
oc create secret generic logging-loki-s3 \
  -n openshift-logging \
  --from-literal=bucketnames=loki-logs \
  --from-literal=endpoint=http://minio.openshift-logging.svc:9000 \
  --from-literal=access_key_id=minioadmin \
  --from-literal=access_key_secret=minioadmin \
  --dry-run=client -o yaml | oc apply -f -
success "logging-loki-s3 secret created"

# --------------------------------------------------------------------------
# 11. Create HyperConverged CR (activates OpenShift Virtualization)
# --------------------------------------------------------------------------
section "Waiting for OpenShift Virtualization operator to be ready..."
info "This may take a few minutes..."

RETRIES=30
for i in $(seq 1 $RETRIES); do
    CSV=$(oc get csv -n openshift-cnv -l operators.coreos.com/kubevirt-hyperconverged.openshift-cnv -o jsonpath='{.items[0].metadata.name}' 2>/dev/null)
    PHASE=$(oc get csv "$CSV" -n openshift-cnv -o jsonpath='{.status.phase}' 2>/dev/null)
    if [ "$PHASE" = "Succeeded" ]; then
        success "OpenShift Virtualization operator is ready"
        break
    fi
    echo -n "."
    sleep 10
done

info "Creating HyperConverged CR..."
oc apply -f - <<'EOF'
apiVersion: hco.kubevirt.io/v1beta1
kind: HyperConverged
metadata:
  name: kubevirt-hyperconverged
  namespace: openshift-cnv
spec: {}
EOF

# --------------------------------------------------------------------------
# 12. Fix Tempo Operator ServiceMonitor (bearerTokenFile → secret ref)
# --------------------------------------------------------------------------
info "Waiting for Tempo Operator ServiceMonitor to appear..."
RETRIES=30
for i in $(seq 1 $RETRIES); do
    if oc get servicemonitor tempo-operator-controller-manager-metrics-monitor -n openshift-tempo-operator &>/dev/null; then
        info "Patching Tempo Operator ServiceMonitor to fix bearerTokenFile rejection..."
        oc patch servicemonitor tempo-operator-controller-manager-metrics-monitor \
          -n openshift-tempo-operator --type=json \
          -p '[
            {"op": "remove", "path": "/spec/endpoints/0/bearerTokenFile"},
            {"op": "add", "path": "/spec/endpoints/0/bearerTokenSecret", "value": {"name": "", "key": ""}}
          ]' 2>/dev/null && success "Tempo Operator ServiceMonitor patched" \
            || warn "Could not patch ServiceMonitor — may need manual fix"
        break
    fi
    echo -n "."
    sleep 10
done

# --------------------------------------------------------------------------
# Done
# --------------------------------------------------------------------------
section "Operator Installation Initiated"

echo "Operators may take 5-10 minutes to fully install."
echo ""
echo "Monitor progress with:"
echo "  oc get csv -A | grep -E 'kubevirt|vpa|tempo|loki|logging|observability'"
echo ""
echo "Once all operators show 'Succeeded', run:"
echo "  ./scripts/00-prereqs-check.sh"
echo ""
info "MinIO has been deployed in openshift-logging as the S3 backend for Loki."
info "To use an external S3 provider instead, update the logging-loki-s3 secret:"
echo ""
echo '  oc create secret generic logging-loki-s3 \'
echo '    -n openshift-logging \'
echo '    --from-literal=bucketnames=loki-logs \'
echo '    --from-literal=endpoint=https://s3.amazonaws.com \'
echo '    --from-literal=access_key_id=<KEY> \'
echo '    --from-literal=access_key_secret=<SECRET> \'
echo '    --from-literal=region=us-east-1 \'
echo '    --dry-run=client -o yaml | oc apply -f -'
