import os
import time
import hashlib
from dotenv import load_dotenv

load_dotenv()
from flask import Flask, jsonify, request
from prometheus_client import Counter, Histogram, generate_latest, CONTENT_TYPE_LATEST
from opentelemetry import trace
from opentelemetry.sdk.trace import TracerProvider
from opentelemetry.sdk.trace.export import BatchSpanProcessor
from opentelemetry.exporter.otlp.proto.grpc.trace_exporter import OTLPSpanExporter
from opentelemetry.instrumentation.flask import FlaskInstrumentor
from pythonjsonlogger import jsonlogger
import logging

# Setup structured logging
logger = logging.getLogger()
logHandler = logging.StreamHandler()
formatter = jsonlogger.JsonFormatter()
logHandler.setFormatter(formatter)
logger.addHandler(logHandler)
logger.setLevel(logging.INFO)

# Setup OpenTelemetry
trace.set_tracer_provider(TracerProvider())
tracer = trace.get_tracer(__name__)
otlp_headers = os.getenv("OTEL_EXPORTER_OTLP_HEADERS", "")
otlp_metadata = tuple((k.strip(), v.strip()) for k, v in (h.split("=", 1) for h in otlp_headers.split(",") if "=" in h)) if otlp_headers else None
otlp_exporter = OTLPSpanExporter(endpoint=os.getenv("OTEL_EXPORTER_OTLP_ENDPOINT", "http://localhost:4317"), insecure=True, headers=otlp_metadata)
trace.get_tracer_provider().add_span_processor(BatchSpanProcessor(otlp_exporter))

app = Flask(__name__)
FlaskInstrumentor().instrument_app(app)

# Custom Prometheus metrics
product_requests_counter = Counter(
    'product_catalog_requests_total',
    'Total requests to product catalog',
    ['endpoint', 'method']
)
request_duration = Histogram('product_catalog_request_duration_seconds', 'Request duration')

PRODUCTS = [
    {"id": 1, "name": "Laptop", "description": "15-inch ultrabook, 16GB RAM, 512GB SSD", "price": 999.99, "image_url": "https://via.placeholder.com/150?text=Laptop"},
    {"id": 2, "name": "Smartphone", "description": "6.1-inch OLED display, 128GB storage", "price": 699.99, "image_url": "https://via.placeholder.com/150?text=Phone"},
    {"id": 3, "name": "Headphones", "description": "Wireless noise-cancelling, 30hr battery", "price": 149.99, "image_url": "https://via.placeholder.com/150?text=Headphones"},
    {"id": 4, "name": "Monitor", "description": "27-inch 4K IPS, USB-C with 65W charging", "price": 399.99, "image_url": "https://via.placeholder.com/150?text=Monitor"},
    {"id": 5, "name": "Keyboard", "description": "Mechanical, hot-swappable switches, RGB", "price": 79.99, "image_url": "https://via.placeholder.com/150?text=Keyboard"},
    {"id": 6, "name": "Mouse", "description": "Ergonomic wireless, 25K DPI sensor", "price": 49.99, "image_url": "https://via.placeholder.com/150?text=Mouse"}
]

def simulate_cpu_work():
    """Simulate CPU work to make scaling visible"""
    result = 0
    for i in range(10000):
        result += hashlib.md5(str(i).encode()).hexdigest().__hash__()
    return result

@app.route('/products', methods=['GET'])
@request_duration.time()
def get_products():
    product_requests_counter.labels(endpoint='/products', method='GET').inc()
    simulate_cpu_work()
    logger.info('Retrieved all products', extra={'endpoint': '/products', 'count': len(PRODUCTS)})
    return jsonify(PRODUCTS)

@app.route('/products/<int:product_id>', methods=['GET'])
@request_duration.time()
def get_product(product_id):
    product_requests_counter.labels(endpoint='/products/:id', method='GET').inc()
    simulate_cpu_work()
    product = next((p for p in PRODUCTS if p['id'] == product_id), None)
    if product:
        logger.info('Retrieved product', extra={'product_id': product_id})
        return jsonify(product)
    logger.warning('Product not found', extra={'product_id': product_id})
    return jsonify({"error": "Product not found"}), 404

@app.route('/health', methods=['GET'])
def health():
    return jsonify({"status": "ok"})

@app.route('/metrics', methods=['GET'])
def metrics():
    return generate_latest(), 200, {'Content-Type': CONTENT_TYPE_LATEST}

if __name__ == '__main__':
    app.run(host='0.0.0.0', port=8080)
