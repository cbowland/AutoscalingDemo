import os
import json
import time
from dotenv import load_dotenv

load_dotenv()
from flask import Flask, request, jsonify
from prometheus_client import Counter, Histogram, generate_latest, CONTENT_TYPE_LATEST
from opentelemetry import trace
from opentelemetry.sdk.trace import TracerProvider
from opentelemetry.sdk.trace.export import BatchSpanProcessor
from opentelemetry.exporter.otlp.proto.grpc.trace_exporter import OTLPSpanExporter
from opentelemetry.instrumentation.flask import FlaskInstrumentor
from pythonjsonlogger import jsonlogger
import logging

# Configure structured JSON logging
logger = logging.getLogger()
logHandler = logging.StreamHandler()
formatter = jsonlogger.JsonFormatter('%(asctime)s %(name)s %(levelname)s %(message)s')
logHandler.setFormatter(formatter)
logger.addHandler(logHandler)
logger.setLevel(logging.INFO)

# Initialize Flask app
app = Flask(__name__)

# Initialize OpenTelemetry tracing
trace.set_tracer_provider(TracerProvider())
tracer = trace.get_tracer(__name__)
otlp_headers = os.getenv("OTEL_EXPORTER_OTLP_HEADERS", "")
otlp_metadata = tuple((k.strip(), v.strip()) for k, v in (h.split("=", 1) for h in otlp_headers.split(",") if "=" in h)) if otlp_headers else None
otlp_exporter = OTLPSpanExporter(endpoint=os.getenv("OTEL_EXPORTER_OTLP_ENDPOINT", "http://localhost:4317"), insecure=True, headers=otlp_metadata)
trace.get_tracer_provider().add_span_processor(BatchSpanProcessor(otlp_exporter))

FlaskInstrumentor().instrument_app(app)

# Prometheus metrics
request_counter = Counter('cart_requests_total', 'Total cart requests', ['method', 'endpoint'])
request_duration = Histogram('cart_request_duration_seconds', 'Cart request duration')

# In-memory cart storage
cart = {}

def cpu_heavy_work(data):
    """Simulate CPU-heavy serialization work for VPA demonstration"""
    for _ in range(100):
        serialized = json.dumps(data)
        json.loads(serialized)

@app.route('/cart', methods=['GET'])
def get_cart():
    with tracer.start_as_current_span("get_cart"):
        request_counter.labels(method='GET', endpoint='/cart').inc()
        start_time = time.time()

        cpu_heavy_work(cart)

        duration = time.time() - start_time
        request_duration.observe(duration)
        logger.info('Cart retrieved', extra={'cart_size': len(cart), 'duration': duration})

        return jsonify({'cart': cart})

@app.route('/cart/add', methods=['POST'])
def add_to_cart():
    with tracer.start_as_current_span("add_to_cart"):
        request_counter.labels(method='POST', endpoint='/cart/add').inc()
        start_time = time.time()

        data = request.get_json()
        product_id = data.get('product_id')
        quantity = data.get('quantity', 1)

        if not product_id:
            return jsonify({'error': 'product_id is required'}), 400

        cart[product_id] = cart.get(product_id, 0) + quantity

        cpu_heavy_work(cart)

        duration = time.time() - start_time
        request_duration.observe(duration)
        logger.info('Product added to cart', extra={'product_id': product_id, 'quantity': quantity, 'duration': duration})

        return jsonify({'cart': cart, 'message': 'Product added'})

@app.route('/cart/clear', methods=['POST'])
def clear_cart():
    with tracer.start_as_current_span("clear_cart"):
        request_counter.labels(method='POST', endpoint='/cart/clear').inc()
        start_time = time.time()

        cart.clear()

        cpu_heavy_work(cart)

        duration = time.time() - start_time
        request_duration.observe(duration)
        logger.info('Cart cleared', extra={'duration': duration})

        return jsonify({'cart': cart, 'message': 'Cart cleared'})

@app.route('/health', methods=['GET'])
def health():
    return jsonify({'status': 'ok'})

@app.route('/metrics', methods=['GET'])
def metrics():
    return generate_latest(), 200, {'Content-Type': CONTENT_TYPE_LATEST}

if __name__ == '__main__':
    app.run(host='0.0.0.0', port=8080)
