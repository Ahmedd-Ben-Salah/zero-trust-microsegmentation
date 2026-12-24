FEATURES = [
    "rbac_denied_rate",
    "ssl_no_cert_rate",
    "router_drop_rate",
    "tcp_established",
    "request_rate",
]

GROUPS = {
    "identity": ["rbac_denied_rate", "ssl_no_cert_rate"],
    "ddos": ["router_drop_rate", "tcp_established", "request_rate"],
}

QUERIES = {
    "rbac_denied_rate": "sum(rate(envoy_http_rbac_denied[1m]))",
    "ssl_no_cert_rate": "sum(rate(envoy_listener_ssl_fail_verify_no_cert[1m]))",
    "router_drop_rate": "sum(rate(router_forward_drop_total[1m]))",
    "tcp_established": "sum(baseline_tcp_connections_established)",
    "request_rate": "sum(rate(envoy_http_downstream_rq_total[1m]))",
}
