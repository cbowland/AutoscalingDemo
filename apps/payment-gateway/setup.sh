#!/bin/bash
set -e

echo "Installing Python 3 and pip..."
dnf install -y python3 python3-pip

echo "Creating application directory..."
mkdir -p /opt/payment-gateway

echo "Writing application code..."
cat > /opt/payment-gateway/app.py << 'EOF'
import os
import time
import random
import uuid
import logging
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
otlp_exporter = OTLPSpanExporter(
    endpoint=os.getenv("OTEL_EXPORTER_OTLP_ENDPOINT", "localhost:4317"),
    insecure=True
)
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
EOF

echo "Installing Python dependencies..."
pip3 install flask gunicorn prometheus_client opentelemetry-api opentelemetry-sdk opentelemetry-instrumentation-flask opentelemetry-exporter-otlp-proto-grpc python-json-logger

echo "Creating systemd service..."
cat > /etc/systemd/system/payment-gateway.service << 'EOF'
[Unit]
Description=Legacy Payment Gateway Service
After=network.target

[Service]
Type=notify
User=root
WorkingDirectory=/opt/payment-gateway
Environment="OTEL_EXPORTER_OTLP_ENDPOINT=localhost:4317"
ExecStart=/usr/local/bin/gunicorn --bind 0.0.0.0:8080 --workers 4 --timeout 120 app:app
Restart=always
RestartSec=10

[Install]
WantedBy=multi-user.target
EOF

echo "Opening firewall port 8080..."
firewall-cmd --permanent --add-port=8080/tcp || true
firewall-cmd --reload || true

echo "Enabling and starting payment-gateway service..."
systemctl daemon-reload
systemctl enable payment-gateway
systemctl start payment-gateway

echo "Payment gateway setup complete!"
systemctl status payment-gateway
