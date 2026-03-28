import os
import time
import random
import uuid
import logging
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

app = Flask(__name__)

# Configure structured JSON logging
logger = logging.getLogger()
logHandler = logging.StreamHandler()
formatter = jsonlogger.JsonFormatter('%(asctime)s %(name)s %(levelname)s %(message)s')
logHandler.setFormatter(formatter)
logger.addHandler(logHandler)
logger.setLevel(logging.INFO)

# OpenTelemetry tracing setup
trace.set_tracer_provider(TracerProvider())
otlp_endpoint = os.getenv("OTEL_EXPORTER_OTLP_ENDPOINT", "http://localhost:4317")
otlp_headers = os.getenv("OTEL_EXPORTER_OTLP_HEADERS", "")
otlp_metadata = tuple((k.strip(), v.strip()) for k, v in (h.split("=", 1) for h in otlp_headers.split(",") if "=" in h)) if otlp_headers else None
otlp_exporter = OTLPSpanExporter(endpoint=otlp_endpoint, insecure=True, headers=otlp_metadata)
trace.get_tracer_provider().add_span_processor(BatchSpanProcessor(otlp_exporter))
FlaskInstrumentor().instrument_app(app)
tracer = trace.get_tracer(__name__)

# Prometheus metrics
payment_requests = Counter('payment_requests_total', 'Total payment requests', ['status'])
payment_duration = Histogram('payment_processing_seconds', 'Payment processing duration')

@app.route('/process-payment', methods=['POST'])
def process_payment():
    with tracer.start_as_current_span("process_payment"):
        start_time = time.time()
        data = request.get_json()
        order_id = data.get('order_id')
        amount = data.get('amount')

        logger.info('Payment processing started', extra={'order_id': order_id, 'amount': amount})

        # Simulate processing time
        processing_time = random.uniform(0.5, 1.5)
        time.sleep(processing_time)

        # 10% chance of decline
        status = 'declined' if random.random() < 0.1 else 'approved'
        transaction_id = str(uuid.uuid4())

        payment_requests.labels(status=status).inc()
        payment_duration.observe(time.time() - start_time)

        logger.info('Payment processed', extra={'order_id': order_id, 'status': status, 'transaction_id': transaction_id})

        return jsonify({'status': status, 'transaction_id': transaction_id})

@app.route('/health', methods=['GET'])
def health():
    return jsonify({'status': 'ok', 'system': 'legacy-payment-gateway'})

@app.route('/metrics', methods=['GET'])
def metrics():
    return generate_latest(), 200, {'Content-Type': CONTENT_TYPE_LATEST}

if __name__ == '__main__':
    app.run(host='0.0.0.0', port=8080)
