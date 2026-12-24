#!/bin/bash
set -e
cd "$(dirname "$0")/.."
MON_CONT="clab-baseline-monitoring"

docker rm -f baseline-prometheus baseline-grafana baseline-exp-nginx baseline-exp-api baseline-exp-db >/dev/null 2>&1 || true

for svc in nginx api db; do
  docker run -d --name "baseline-exp-${svc}" \
   --network "container:clab-baseline-${svc}" \
   -v "$(pwd)/monitoring/baseline/net_exporter.py:/app/net_exporter.py:ro" \
   python:3.11-alpine \
   python /app/net_exporter.py
done

docker run -d --name baseline-prometheus \
  --network "container:${MON_CONT}" \
  -v "$(pwd)/monitoring/baseline/prometheus/prometheus.yml:/etc/prometheus/prometheus.yml:ro" \
  -v "baseline_prometheus_data:/prometheus" \
  prom/prometheus:v3.5.5 \
  --config.file=/etc/prometheus/prometheus.yml \
  --storage.tsdb.path=/prometheus \
  --web.listen-address="0.0.0.0:9090"

docker run -d --name baseline-grafana \
  --network "container:${MON_CONT}" \
  -e GF_SECURITY_ADMIN_USER=admin \
  -e GF_SECURITY_ADMIN_PASSWORD=admin \
  -e GF_AUTH_ANONYMOUS_ENABLED=true \
  -e GF_AUTH_ANONYMOUS_ORG_ROLE=Viewer \
  -v "$(pwd)/monitoring/baseline/grafana/provisioning:/etc/grafana/provisioning:ro" \
  -v "$(pwd)/monitoring/baseline/grafana/dashboards:/var/lib/grafana/dashboards:ro" \
  grafana/grafana:13.1.4

echo "Baseline monitoring ready!"
