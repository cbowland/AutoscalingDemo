import os
import time
import json
import logging
from dotenv import load_dotenv

load_dotenv()
from datetime import datetime
from collections import deque
from flask import Flask, request, jsonify
from prometheus_client import Counter, Histogram, generate_latest, CONTENT_TYPE_LATEST
import requests
from opentelemetry import trace
from opentelemetry.sdk.trace import TracerProvider
from opentelemetry.sdk.trace.export import BatchSpanProcessor
from opentelemetry.exporter.otlp.proto.grpc.trace_exporter import OTLPSpanExporter
from opentelemetry.instrumentation.flask import FlaskInstrumentor
from opentelemetry.instrumentation.requests import RequestsInstrumentor
from opentelemetry.sdk.resources import Resource
from pythonjsonlogger import jsonlogger

# Configure structured JSON logging
logger = logging.getLogger()
logHandler = logging.StreamHandler()
formatter = jsonlogger.JsonFormatter('%(asctime)s %(name)s %(levelname)s %(message)s')
logHandler.setFormatter(formatter)
logger.addHandler(logHandler)
logger.setLevel(logging.INFO)

# Initialize OpenTelemetry
resource = Resource(attributes={"service.name": "order-service"})
trace.set_tracer_provider(TracerProvider(resource=resource))
otlp_headers = os.getenv("OTEL_EXPORTER_OTLP_HEADERS", "")
otlp_metadata = tuple((k.strip(), v.strip()) for k, v in (h.split("=", 1) for h in otlp_headers.split(",") if "=" in h)) if otlp_headers else None
otlp_exporter = OTLPSpanExporter(endpoint=os.getenv("OTEL_EXPORTER_OTLP_ENDPOINT", "http://localhost:4317"), insecure=True, headers=otlp_metadata)
trace.get_tracer_provider().add_span_processor(BatchSpanProcessor(otlp_exporter))
tracer = trace.get_tracer(__name__)

# Initialize Flask app
app = Flask(__name__)
FlaskInstrumentor().instrument_app(app)
RequestsInstrumentor().instrument()

# Prometheus metrics
order_counter = Counter('order_service_orders_total', 'Total number of orders processed')
order_duration = Histogram('order_service_order_duration_seconds', 'Order processing duration')

# In-memory order storage (last 100 orders)
recent_orders = deque(maxlen=100)

PAYMENT_GATEWAY_URL = os.getenv("PAYMENT_GATEWAY_URL", "http://payment-gateway:8080/process-payment")

@app.route('/health', methods=['GET'])
def health():
    return jsonify({"status": "ok"})

@app.route('/orders', methods=['GET'])
def get_orders():
    return jsonify(list(recent_orders))

@app.route('/orders', methods=['POST'])
@order_duration.time()
def create_order():
    with tracer.start_as_current_span("process_order") as span:
        order_data = request.get_json()
        logger.info("Processing order", extra={"order_id": order_data.get("order_id")})

        # Call payment gateway
        payment_success = False
        payment_warning = None

        try:
            with tracer.start_as_current_span("call_payment_gateway"):
                payment_response = requests.post(
                    PAYMENT_GATEWAY_URL,
                    json={"amount": order_data.get("amount", 100), "order_id": order_data.get("order_id")},
                    timeout=5
                )
                payment_success = payment_response.status_code == 200
                span.set_attribute("payment.status", "success" if payment_success else "failed")
        except Exception as e:
            logger.warning("Payment gateway unavailable, using mock success", extra={"error": str(e)})
            payment_success = True
            payment_warning = "Payment gateway unavailable - mock success"
            span.set_attribute("payment.status", "mock_success")

        # Allocate 5MB memory buffer to trigger memory-based HPA
        buffer = bytearray(5 * 1024 * 1024)  # 5MB allocation
        time.sleep(2)  # Hold the buffer for 2 seconds
        del buffer  # Explicitly free the buffer

        # Create order record
        order = {
            "order_id": order_data.get("order_id", f"ORD-{int(time.time())}"),
            "items": order_data.get("items", []),
            "amount": order_data.get("amount", 100),
            "status": "confirmed" if payment_success else "failed",
            "timestamp": datetime.utcnow().isoformat(),
            "payment_warning": payment_warning
        }

        recent_orders.append(order)
        order_counter.inc()

        logger.info("Order processed successfully", extra={"order_id": order["order_id"], "status": order["status"]})
        return jsonify(order), 201

@app.route('/metrics', methods=['GET'])
def metrics():
    return generate_latest(), 200, {'Content-Type': CONTENT_TYPE_LATEST}

if __name__ == '__main__':
    app.run(host='0.0.0.0', port=8080)
