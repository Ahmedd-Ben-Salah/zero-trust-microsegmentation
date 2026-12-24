#!/bin/bash
set -e
cd "$(dirname "$0")/.."
MON_CONT="clab-zerotrust-monitoring"

docker rm -f zt-prometheus zt-grafana >/dev/null 2>&1 || true

docker run -d --name zt-prometheus \
  --network "container:${MON_CONT}" \
  -v "$(pwd)/monitoring/zerotrust/prometheus/prometheus.yml:/etc/prometheus/prometheus.yml:ro" \
  prom/prometheus:v3.5.5 \
  --config.file=/etc/prometheus/prometheus.yml \
  --web.listen-address="0.0.0.0:9090"

docker run -d --name zt-grafana \
  --network "container:${MON_CONT}" \
  -e GF_SECURITY_ADMIN_USER=admin \
  -e GF_SECURITY_ADMIN_PASSWORD=admin \
  -e GF_AUTH_ANONYMOUS_ENABLED=true \
  -e GF_AUTH_ANONYMOUS_ORG_ROLE=Viewer \
  -v "$(pwd)/monitoring/zerotrust/grafana/provisioning:/etc/grafana/provisioning:ro" \
  -v "$(pwd)/monitoring/zerotrust/grafana/dashboards:/var/lib/grafana/dashboards:ro" \
  grafana/grafana:13.1.4
