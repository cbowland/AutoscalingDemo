import os
import logging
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
otlp_exporter = OTLPSpanExporter(endpoint=otlp_endpoint, insecure=True)
trace.get_tracer_provider().add_span_processor(BatchSpanProcessor(otlp_exporter))
tracer = trace.get_tracer(__name__)

app = Flask(__name__)
FlaskInstrumentor().instrument_app(app)
RequestsInstrumentor().instrument()

# Prometheus metrics
REQUEST_COUNT = Counter('web_frontend_requests_total', 'Total requests', ['method', 'endpoint', 'status'])
REQUEST_DURATION = Histogram('web_frontend_request_duration_seconds', 'Request duration')

VERSION = os.getenv("VERSION", "v1")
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
        cart_items = [{"name": k, "quantity": v, "price": 0} for k, v in cart_data.items()]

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

@app.route('/health')
def health():
    return jsonify({"status": "healthy", "version": VERSION}), 200

@app.route('/metrics')
def metrics():
    return generate_latest()

if __name__ == '__main__':
    app.run(host='0.0.0.0', port=8080)
