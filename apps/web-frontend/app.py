import os
import logging
import math
import time
from datetime import datetime, timezone
from dotenv import load_dotenv

load_dotenv()
from flask import Flask, render_template, request, jsonify
from prometheus_client import Counter, Histogram, generate_latest
from pythonjsonlogger import jsonlogger
import requests
from opentelemetry import trace
from opentelemetry.sdk.trace import TracerProvider
from opentelemetry.sdk.trace.export import BatchSpanProcessor
from opentelemetry.exporter.otlp.proto.grpc.trace_exporter import OTLPSpanExporter
from opentelemetry.instrumentation.flask import FlaskInstrumentor
from opentelemetry.instrumentation.requests import RequestsInstrumentor

try:
    from kubernetes import client as k8s_client, config as k8s_config
    try:
        k8s_config.load_incluster_config()
    except k8s_config.ConfigException:
        k8s_config.load_kube_config()
    K8S_AVAILABLE = True
except Exception:
    K8S_AVAILABLE = False

# Setup structured logging
logger = logging.getLogger()
logHandler = logging.StreamHandler()
formatter = jsonlogger.JsonFormatter()
logHandler.setFormatter(formatter)
logger.addHandler(logHandler)
logger.setLevel(logging.INFO)

# Setup OpenTelemetry
trace.set_tracer_provider(TracerProvider())
otlp_endpoint = os.getenv("OTEL_EXPORTER_OTLP_ENDPOINT", "http://localhost:4317")
otlp_headers = os.getenv("OTEL_EXPORTER_OTLP_HEADERS", "")
otlp_metadata = tuple((k.strip(), v.strip()) for k, v in (h.split("=", 1) for h in otlp_headers.split(",") if "=" in h)) if otlp_headers else None
otlp_exporter = OTLPSpanExporter(endpoint=otlp_endpoint, insecure=True, headers=otlp_metadata)
trace.get_tracer_provider().add_span_processor(BatchSpanProcessor(otlp_exporter))
tracer = trace.get_tracer(__name__)

app = Flask(__name__)
FlaskInstrumentor().instrument_app(app)
RequestsInstrumentor().instrument()

# Prometheus metrics
REQUEST_COUNT = Counter('web_frontend_requests_total', 'Total requests', ['method', 'endpoint', 'status'])
REQUEST_DURATION = Histogram('web_frontend_request_duration_seconds', 'Request duration')

VERSION = os.getenv("VERSION", "v1")
NAMESPACE = os.getenv("NAMESPACE", "shopscale")
PRODUCT_CATALOG_URL = os.getenv("PRODUCT_CATALOG_URL", "http://product-catalog:8080")
CART_SERVICE_URL = os.getenv("CART_SERVICE_URL", "http://cart-service:8080")
ORDER_SERVICE_URL = os.getenv("ORDER_SERVICE_URL", "http://order-service:8080")

@app.route('/')
@REQUEST_DURATION.time()
def index():
    try:
        products_response = requests.get(f"{PRODUCT_CATALOG_URL}/products", timeout=5)
        products = products_response.json() if products_response.ok else []

        cart_response = requests.get(f"{CART_SERVICE_URL}/cart", timeout=5)
        cart_data = cart_response.json().get("cart", {}) if cart_response.ok else {}
        product_map = {str(p["id"]): p for p in products}
        cart_items = [{"name": product_map.get(k, {}).get("name", k), "quantity": v, "description": product_map.get(k, {}).get("description", ""), "price": product_map.get(k, {}).get("price", 0)} for k, v in cart_data.items()]

        REQUEST_COUNT.labels(method='GET', endpoint='/', status=200).inc()
        logger.info("Rendered storefront", extra={"version": VERSION, "products_count": len(products)})

        template = f"index_{VERSION}.html"
        return render_template(template, products=products, cart_items=cart_items, cart_total=0, version=VERSION)
    except Exception as e:
        REQUEST_COUNT.labels(method='GET', endpoint='/', status=500).inc()
        logger.error("Error rendering storefront", extra={"error": str(e)})
        return jsonify({"error": "Service unavailable"}), 500

@app.route('/products')
@REQUEST_DURATION.time()
def products():
    try:
        response = requests.get(f"{PRODUCT_CATALOG_URL}/products", timeout=5)
        REQUEST_COUNT.labels(method='GET', endpoint='/products', status=response.status_code).inc()
        return jsonify(response.json()), response.status_code
    except Exception as e:
        REQUEST_COUNT.labels(method='GET', endpoint='/products', status=500).inc()
        return jsonify({"error": "Service unavailable"}), 500

@app.route('/add-to-cart', methods=['POST'])
@REQUEST_DURATION.time()
def add_to_cart():
    try:
        response = requests.post(f"{CART_SERVICE_URL}/cart/add", json=request.get_json(), timeout=5)
        REQUEST_COUNT.labels(method='POST', endpoint='/add-to-cart', status=response.status_code).inc()
        return jsonify(response.json()), response.status_code
    except Exception as e:
        REQUEST_COUNT.labels(method='POST', endpoint='/add-to-cart', status=500).inc()
        logger.error("Error adding to cart", extra={"error": str(e)})
        return jsonify({"error": "Service unavailable"}), 500

@app.route('/checkout', methods=['POST'])
@REQUEST_DURATION.time()
def checkout():
    try:
        response = requests.post(f"{ORDER_SERVICE_URL}/orders", json=request.get_json(), timeout=10)
        REQUEST_COUNT.labels(method='POST', endpoint='/checkout', status=response.status_code).inc()
        return jsonify(response.json()), response.status_code
    except Exception as e:
        REQUEST_COUNT.labels(method='POST', endpoint='/checkout', status=500).inc()
        logger.error("Error during checkout", extra={"error": str(e)})
        return jsonify({"error": "Service unavailable"}), 500

@app.route('/dashboard')
def dashboard():
    return render_template('dashboard.html', version=VERSION)

@app.route('/dashboard/help')
def dashboard_help():
    return render_template('dashboard-help.html')

@app.route('/dashboard/observability')
def observability_guide():
    return render_template('observability-guide.html')

@app.route('/dashboard/analysis')
def dashboard_analysis():
    return render_template('dashboard-analysis.html', version=VERSION)


@app.route('/api/cluster-status')
def cluster_status():
    if not K8S_AVAILABLE:
        return jsonify({"error": "Kubernetes API not available"}), 503

    v1 = k8s_client.CoreV1Api()
    autoscaling_v2 = k8s_client.AutoscalingV2Api()
    custom_api = k8s_client.CustomObjectsApi()

    # Get pods
    pods_list = v1.list_namespaced_pod(NAMESPACE)
    pods = []
    for pod in pods_list.items:
        containers = []
        for c in pod.spec.containers:
            req = c.resources.requests or {} if c.resources else {}
            lim = c.resources.limits or {} if c.resources else {}
            containers.append({
                "name": c.name,
                "requests": {"cpu": str(req.get("cpu", "")), "memory": str(req.get("memory", ""))},
                "limits": {"cpu": str(lim.get("cpu", "")), "memory": str(lim.get("memory", ""))},
            })

        # Container statuses for actual usage info
        container_statuses = []
        if pod.status.container_statuses:
            for cs in pod.status.container_statuses:
                container_statuses.append({
                    "name": cs.name,
                    "ready": cs.ready,
                    "restart_count": cs.restart_count,
                    "state": "running" if cs.state.running else "waiting" if cs.state.waiting else "terminated",
                })

        app_label = pod.metadata.labels.get("app", "unknown") if pod.metadata.labels else "unknown"
        pods.append({
            "name": pod.metadata.name,
            "app": app_label,
            "phase": pod.status.phase,
            "node": pod.spec.node_name,
            "start_time": pod.status.start_time.isoformat() if pod.status.start_time else None,
            "containers": containers,
            "container_statuses": container_statuses,
        })

    # Get HPAs
    hpa_list = autoscaling_v2.list_namespaced_horizontal_pod_autoscaler(NAMESPACE)
    hpas = []
    for hpa in hpa_list.items:
        metrics_info = []
        if hpa.spec.metrics:
            for m in hpa.spec.metrics:
                if m.type == "Resource":
                    metrics_info.append({
                        "type": "Resource",
                        "name": m.resource.name,
                        "target": m.resource.target.average_utilization or str(m.resource.target.average_value or ""),
                    })
                elif m.type == "Pods":
                    metrics_info.append({
                        "type": "Pods",
                        "name": m.pods.metric.name,
                        "target": str(m.pods.target.average_value or ""),
                    })

        current_metrics = []
        if hpa.status.current_metrics:
            for cm in hpa.status.current_metrics:
                if cm.type == "Resource" and cm.resource:
                    current_metrics.append({
                        "type": "Resource",
                        "name": cm.resource.name,
                        "current": cm.resource.current.average_utilization or str(cm.resource.current.average_value or ""),
                    })
                elif cm.type == "Pods" and cm.pods:
                    current_metrics.append({
                        "type": "Pods",
                        "name": cm.pods.metric.name,
                        "current": str(cm.pods.current.average_value or ""),
                    })

        hpas.append({
            "name": hpa.metadata.name,
            "target": hpa.spec.scale_target_ref.name,
            "min_replicas": hpa.spec.min_replicas,
            "max_replicas": hpa.spec.max_replicas,
            "current_replicas": hpa.status.current_replicas,
            "desired_replicas": hpa.status.desired_replicas,
            "metrics": metrics_info,
            "current_metrics": current_metrics,
        })

    # Get VPAs
    vpas = []
    try:
        vpa_list = custom_api.list_namespaced_custom_object(
            group="autoscaling.k8s.io", version="v1", namespace=NAMESPACE, plural="verticalpodautoscalers"
        )
        for vpa in vpa_list.get("items", []):
            recommendations = []
            status = vpa.get("status", {})
            if status.get("recommendation", {}).get("containerRecommendations"):
                for rec in status["recommendation"]["containerRecommendations"]:
                    recommendations.append({
                        "container": rec.get("containerName"),
                        "lower_cpu": rec.get("lowerBound", {}).get("cpu"),
                        "lower_memory": rec.get("lowerBound", {}).get("memory"),
                        "target_cpu": rec.get("target", {}).get("cpu"),
                        "target_memory": rec.get("target", {}).get("memory"),
                        "upper_cpu": rec.get("upperBound", {}).get("cpu"),
                        "upper_memory": rec.get("upperBound", {}).get("memory"),
                    })
            vpas.append({
                "name": vpa["metadata"]["name"],
                "target": vpa["spec"].get("targetRef", {}).get("name"),
                "update_mode": vpa["spec"].get("updatePolicy", {}).get("updateMode", "Off"),
                "recommendations": recommendations,
            })
    except Exception:
        pass  # VPA CRD may not be installed

    # Get recent scaling events
    scaling_reasons = {"ScalingReplicaSet", "SuccessfulRescale", "DesiredReplicasComputed",
                       "SuccessfulCreate", "SuccessfulDelete", "EvictedByVPA"}
    events_list = v1.list_namespaced_event(NAMESPACE)
    events = []
    for event in events_list.items:
        if event.reason not in scaling_reasons:
            continue
        timestamp = event.last_timestamp or event.event_time or event.metadata.creation_timestamp
        events.append({
            "message": event.message,
            "reason": event.reason,
            "timestamp": timestamp.isoformat() if timestamp else None,
            "involved_object": event.involved_object.name,
        })
    events.sort(key=lambda e: e["timestamp"] or "", reverse=True)
    events = events[:20]

    # Get pod metrics (from metrics-server)
    pod_metrics = {}
    try:
        metrics_list = custom_api.list_namespaced_custom_object(
            group="metrics.k8s.io", version="v1beta1", namespace=NAMESPACE, plural="pods"
        )
        for pm in metrics_list.get("items", []):
            containers_usage = {}
            for c in pm.get("containers", []):
                containers_usage[c["name"]] = {
                    "cpu": c["usage"].get("cpu", "0"),
                    "memory": c["usage"].get("memory", "0"),
                }
            pod_metrics[pm["metadata"]["name"]] = containers_usage
    except Exception:
        pass  # metrics-server may not be available

    return jsonify({
        "pods": pods,
        "hpas": hpas,
        "vpas": vpas,
        "events": events,
        "pod_metrics": pod_metrics,
        "namespace": NAMESPACE,
    })


THANOS_URL = 'https://thanos-querier.openshift-monitoring.svc:9091/api/v1/query'
THANOS_RANGE_URL = 'https://thanos-querier.openshift-monitoring.svc:9091/api/v1/query_range'
SA_TOKEN_PATH = '/var/run/secrets/kubernetes.io/serviceaccount/token'
SA_CA_PATH = '/var/run/secrets/kubernetes.io/serviceaccount/ca.crt'

RATE_QUERIES = {
    'web-frontend': 'sum(rate(web_frontend_requests_total{namespace="shopscale"}[1m]))',
    'product-catalog': 'sum(rate(product_catalog_requests_total{namespace="shopscale"}[1m]))',
    'cart-service': 'sum(rate(cart_requests_total{namespace="shopscale"}[1m]))',
    'order-service': 'sum(rate(order_service_orders_total{namespace="shopscale"}[1m]))',
    'payment-gateway': 'sum(rate(payment_requests_total{namespace="shopscale"}[1m]))',
}

LATENCY_QUERIES = {
    'web-frontend': 'histogram_quantile(0.95, sum by (le)(rate(web_frontend_request_duration_seconds_bucket{namespace="shopscale"}[5m])))',
    'product-catalog': 'histogram_quantile(0.95, sum by (le)(rate(product_catalog_request_duration_seconds_bucket{namespace="shopscale"}[5m])))',
    'cart-service': 'histogram_quantile(0.95, sum by (le)(rate(cart_request_duration_seconds_bucket{namespace="shopscale"}[5m])))',
    'order-service': 'histogram_quantile(0.95, sum by (le)(rate(order_service_order_duration_seconds_bucket{namespace="shopscale"}[5m])))',
    'payment-gateway': 'histogram_quantile(0.95, sum by (le)(rate(payment_processing_seconds_bucket{namespace="shopscale"}[5m])))',
}


def _query_thanos(query):
    """Execute an instant PromQL query against Thanos Querier."""
    try:
        with open(SA_TOKEN_PATH) as f:
            token = f.read().strip()
    except FileNotFoundError:
        return None
    try:
        resp = requests.get(
            THANOS_URL,
            params={'query': query},
            headers={'Authorization': f'Bearer {token}'},
            verify=False,
            timeout=5,
        )
        if resp.status_code == 200:
            return resp.json()
    except (requests.RequestException, OSError, ValueError):
        pass
    return None


_range_query_errors = []


def _query_thanos_range(query, start, end, step='15s'):
    try:
        with open(SA_TOKEN_PATH) as f:
            token = f.read().strip()
    except FileNotFoundError:
        _range_query_errors.append({'query': query[:80], 'error': 'SA token not found'})
        return []
    try:
        resp = requests.get(
            THANOS_RANGE_URL,
            params={'query': query, 'start': start, 'end': end, 'step': step},
            headers={'Authorization': f'Bearer {token}'},
            verify=False,
            timeout=30,
        )
        if resp.status_code == 200:
            data = resp.json()
            result = data.get('data', {}).get('result', [])
            if not result:
                _range_query_errors.append({'query': query[:80], 'error': 'empty result'})
            return result
        else:
            body = resp.text[:200]
            _range_query_errors.append({'query': query[:80], 'error': f'HTTP {resp.status_code}: {body}'})
    except (requests.RequestException, OSError, ValueError) as e:
        _range_query_errors.append({'query': query[:80], 'error': str(e)})
    return []


def _extract_series_stats(values):
    nums = []
    timestamps = []
    for ts, val in values:
        v = float(val)
        if not math.isnan(v) and not math.isinf(v):
            nums.append(v)
            timestamps.append(datetime.fromtimestamp(ts, tz=timezone.utc).isoformat())
    if not nums:
        return {'peak': 0, 'avg': 0, 'min': 0, 'timestamps': [], 'values': []}
    return {
        'peak': round(max(nums), 2),
        'avg': round(sum(nums) / len(nums), 2),
        'min': round(min(nums), 2),
        'timestamps': timestamps,
        'values': [round(v, 2) for v in nums],
    }


@app.route('/api/service-metrics')
def service_metrics():
    services = {}
    any_query_succeeded = False

    for svc, query in RATE_QUERIES.items():
        result = _query_thanos(query)
        rps = 0.0
        if result and result.get('data', {}).get('result'):
            rps = float(result['data']['result'][0]['value'][1])
            any_query_succeeded = True
        if not math.isnan(rps) and not math.isinf(rps):
            services.setdefault(svc, {})['rps'] = round(rps, 2)
        else:
            services.setdefault(svc, {})['rps'] = 0.0

    for svc, query in LATENCY_QUERIES.items():
        result = _query_thanos(query)
        latency_ms = 0.0
        if result and result.get('data', {}).get('result'):
            val = float(result['data']['result'][0]['value'][1])
            any_query_succeeded = True
            if not math.isnan(val):
                latency_ms = round(val * 1000, 1)
        services.setdefault(svc, {})['p95_latency_ms'] = latency_ms

    response = {
        'services': services,
        'timestamp': datetime.now(timezone.utc).isoformat(),
    }

    if not any_query_succeeded:
        response['error'] = 'metrics unavailable'

    return jsonify(response)


VALID_PROFILES = {'ramp', 'spike', 'wave', 'step'}


@app.route('/api/load-profile', methods=['GET'])
def get_load_profile():
    if not K8S_AVAILABLE:
        return jsonify({'error': 'Kubernetes API not available'}), 503
    try:
        v1 = k8s_client.CoreV1Api()
        apps_v1 = k8s_client.AppsV1Api()
        cm = v1.read_namespaced_config_map('loadgen-config', NAMESPACE)
        deploy = apps_v1.read_namespaced_deployment('load-generator', NAMESPACE)
        return jsonify({
            'profile': cm.data.get('LOCUST_PROFILE', 'ramp'),
            'users': int(cm.data.get('LOCUST_USERS', '10')),
            'active': (deploy.spec.replicas or 0) > 0,
        })
    except Exception as e:
        return jsonify({'error': str(e)}), 500


@app.route('/api/load-profile', methods=['POST'])
def set_load_profile():
    if not K8S_AVAILABLE:
        return jsonify({'error': 'Kubernetes API not available'}), 503
    data = request.get_json(force=True)
    profile = data.get('profile', '').lower()
    users = int(data.get('users', 100))

    if profile == 'stop':
        try:
            apps_v1 = k8s_client.AppsV1Api()
            apps_v1.patch_namespaced_deployment_scale(
                'load-generator', NAMESPACE,
                body={'spec': {'replicas': 0}},
            )
            return jsonify({'status': 'stopped'})
        except Exception as e:
            return jsonify({'error': str(e)}), 500

    if profile not in VALID_PROFILES:
        return jsonify({'error': f'Invalid profile. Must be one of: {", ".join(sorted(VALID_PROFILES))}, stop'}), 400

    try:
        v1 = k8s_client.CoreV1Api()
        apps_v1 = k8s_client.AppsV1Api()

        v1.patch_namespaced_config_map(
            'loadgen-config', NAMESPACE,
            body={'data': {
                'LOCUST_PROFILE': profile,
                'LOCUST_USERS': str(users),
            }},
        )

        apps_v1.patch_namespaced_deployment_scale(
            'load-generator', NAMESPACE,
            body={'spec': {'replicas': 1}},
        )

        apps_v1.patch_namespaced_deployment(
            'load-generator', NAMESPACE,
            body={
                'spec': {
                    'template': {
                        'metadata': {
                            'annotations': {
                                'shopscale/restartedAt': str(int(time.time())),
                            }
                        }
                    }
                }
            },
        )

        return jsonify({'status': 'started', 'profile': profile, 'users': users})
    except Exception as e:
        return jsonify({'error': str(e)}), 500


EXPORT_QUERIES = {
    'hpa_current_replicas': 'kube_horizontalpodautoscaler_status_current_replicas{namespace="shopscale"}',
    'hpa_desired_replicas': 'kube_horizontalpodautoscaler_status_desired_replicas{namespace="shopscale"}',
    'hpa_max_replicas': 'kube_horizontalpodautoscaler_spec_max_replicas{namespace="shopscale"}',
    'cpu_util_web_frontend': 'sum(rate(container_cpu_usage_seconds_total{namespace="shopscale",container="web-frontend"}[5m])) / sum(kube_pod_container_resource_requests{namespace="shopscale",container="web-frontend",resource="cpu"}) * 100',
    'cpu_util_product_catalog': 'sum(rate(container_cpu_usage_seconds_total{namespace="shopscale",container="product-catalog"}[5m])) / sum(kube_pod_container_resource_requests{namespace="shopscale",container="product-catalog",resource="cpu"}) * 100',
    'mem_util_order_service': 'sum(container_memory_working_set_bytes{namespace="shopscale",container="order-service"}) / sum(kube_pod_container_resource_requests{namespace="shopscale",container="order-service",resource="memory"}) * 100',
    'scaling_events': 'changes(kube_horizontalpodautoscaler_status_current_replicas{namespace="shopscale"}[5m])',
}

HPA_SERVICE_MAP = {
    'web-frontend-v1': {'metric': 'cpu', 'target': 50, 'cpu_query': 'cpu_util_web_frontend', 'rate_key': 'web-frontend'},
    'product-catalog': {'metric': 'cpu', 'target': 50, 'cpu_query': 'cpu_util_product_catalog', 'rate_key': 'product-catalog'},
    'order-service': {'metric': 'memory', 'target': 60, 'mem_query': 'mem_util_order_service', 'rate_key': 'order-service'},
}


def _generate_recommendation(svc_name, svc_config, stats):
    peak_util = stats.get('peak_utilization', 0)
    peak_replicas = stats.get('peak_replicas', 0)
    max_replicas = stats.get('max_replicas', 0)
    target = svc_config['target']

    if peak_replicas >= max_replicas and max_replicas > 0:
        return f"Hit HPA ceiling ({peak_replicas}/{max_replicas} replicas) — consider raising maxReplicas"
    if peak_util > target * 0.9:
        return f"Peak utilization {peak_util:.0f}% near target {target}% — consider increasing resource requests or lowering HPA target"
    if peak_util < target * 0.3 and peak_util > 0:
        return f"Peak utilization only {peak_util:.0f}% vs target {target}% — over-provisioned, consider reducing resource requests"
    if svc_config['metric'] == 'memory' and peak_util > 0:
        return f"Memory-based scaling (peak {peak_util:.0f}%) — memory is sticky after load drops, consider VPA or higher base request"
    if peak_util > 0:
        return f"Peak utilization {peak_util:.0f}% with {peak_replicas}/{max_replicas} replicas — current requests adequate"
    return "No utilization data collected during this period"


@app.route('/api/export-analysis')
def export_analysis():
    duration = min(int(request.args.get('duration', 30)), 1440)
    now = time.time()
    start = now - (duration * 60)
    end = now

    _range_query_errors.clear()

    range_results = {}
    for key, query in EXPORT_QUERIES.items():
        range_results[key] = _query_thanos_range(query, start, end)

    for svc, query in RATE_QUERIES.items():
        range_results[f'rate_{svc}'] = _query_thanos_range(query, start, end)
    for svc, query in LATENCY_QUERIES.items():
        range_results[f'latency_{svc}'] = _query_thanos_range(query, start, end)

    def _find_series(results, label_match):
        for series in results:
            labels = series.get('metric', {})
            if all(labels.get(k) == v for k, v in label_match.items()):
                return series.get('values', [])
        return []

    services = {}
    for svc_name, svc_config in HPA_SERVICE_MAP.items():
        replicas_values = _find_series(
            range_results.get('hpa_current_replicas', []),
            {'horizontalpodautoscaler': svc_name}
        )
        desired_values = _find_series(
            range_results.get('hpa_desired_replicas', []),
            {'horizontalpodautoscaler': svc_name}
        )
        max_values = _find_series(
            range_results.get('hpa_max_replicas', []),
            {'horizontalpodautoscaler': svc_name}
        )

        util_key = svc_config.get('cpu_query') or svc_config.get('mem_query', '')
        util_values = []
        for series in range_results.get(util_key, []):
            util_values = series.get('values', [])
            break

        rate_key = svc_config.get('rate_key', svc_name)
        rate_series = range_results.get(f'rate_{rate_key}', [])
        rate_values = rate_series[0].get('values', []) if rate_series else []

        latency_series = range_results.get(f'latency_{rate_key}', [])
        latency_values = latency_series[0].get('values', []) if latency_series else []

        scaling_values = _find_series(
            range_results.get('scaling_events', []),
            {'horizontalpodautoscaler': svc_name}
        )

        replicas_stats = _extract_series_stats(replicas_values)
        util_stats = _extract_series_stats(util_values)
        rate_stats = _extract_series_stats(rate_values)
        latency_stats = _extract_series_stats(latency_values)
        max_stats = _extract_series_stats(max_values)
        scaling_stats = _extract_series_stats(scaling_values)

        svc_data = {
            'hpa_metric': svc_config['metric'],
            'hpa_target': svc_config['target'],
            'max_replicas': int(max_stats['peak']) if max_stats['peak'] else 0,
            'peak_replicas': int(replicas_stats['peak']),
            'peak_desired_replicas': int(_extract_series_stats(desired_values)['peak']),
            'peak_utilization': util_stats['peak'],
            'avg_utilization': util_stats['avg'],
            'avg_rps': rate_stats['avg'],
            'peak_rps': rate_stats['peak'],
            'avg_p95_latency_ms': round(latency_stats['avg'] * 1000, 1) if latency_stats['avg'] else 0,
            'peak_p95_latency_ms': round(latency_stats['peak'] * 1000, 1) if latency_stats['peak'] else 0,
            'scaling_events': int(scaling_stats['peak']),
            'time_series': {
                'timestamps': replicas_stats['timestamps'],
                'replicas': [int(v) for v in replicas_stats['values']],
                'utilization': util_stats['values'],
            },
        }
        services[svc_name] = svc_data

    recommendations = {}
    for svc_name, svc_config in HPA_SERVICE_MAP.items():
        if svc_name in services:
            recommendations[svc_name] = _generate_recommendation(
                svc_name, svc_config, services[svc_name]
            )

    response = {
        'report': {
            'generated_at': datetime.now(timezone.utc).isoformat(),
            'duration_minutes': duration,
            'namespace': NAMESPACE,
        },
        'services': services,
        'recommendations': recommendations,
    }
    if _range_query_errors:
        response['query_errors'] = list(_range_query_errors)
    return jsonify(response)


@app.route('/health')
def health():
    return jsonify({"status": "healthy", "version": VERSION}), 200

@app.route('/metrics')
def metrics():
    return generate_latest()

if __name__ == '__main__':
    app.run(host='0.0.0.0', port=8080)
