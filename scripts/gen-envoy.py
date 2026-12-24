#!/usr/bin/env python3
"""Generate one Envoy bootstrap per service into identity/envoy/ (JSON is valid YAML)."""
import json, os

TD = "spiffe://labzerotrust.local"
SOCK = "/run/spire/sockets/agent.sock"
EXT = "type.googleapis.com/envoy.extensions"
DB_PORT = 8443
SDS = {"resource_api_version": "V3",
       "api_config_source": {"api_type": "GRPC", "transport_api_version": "V3",
                             "grpc_services": [{"envoy_grpc": {"cluster_name": "spire_agent"}}]}}

def common_tls(me, peer=None):
    c = {"tls_params": {"tls_minimum_protocol_version": "TLSv1_3", "tls_maximum_protocol_version": "TLSv1_3"},
         "tls_certificate_sds_secret_configs": [{"name": f"{TD}/service/{me}", "sds_config": SDS}]}
    bundle = {"name": TD, "sds_config": SDS}
    if peer:
        c["combined_validation_context"] = {
            "default_validation_context": {"match_typed_subject_alt_names": [
                {"san_type": "URI", "matcher": {"exact": f"{TD}/service/{peer}"}}]},
            "validation_context_sds_secret_config": bundle}
    else:
        c["validation_context_sds_secret_config"] = bundle
    return c

def addr(ip, port):
    return {"socket_address": {"address": ip, "port_value": port}}

def tcp_proxy(prefix, cluster):
    return {"name": "envoy.filters.network.tcp_proxy", "typed_config": {
        "@type": f"{EXT}.filters.network.tcp_proxy.v3.TcpProxy",
        "stat_prefix": prefix, "cluster": cluster}}

def ingress(me, allowed, port):
    rbac = {"name": "envoy.filters.network.rbac", "typed_config": {
        "@type": f"{EXT}.filters.network.rbac.v3.RBAC", "stat_prefix": "rbac",
        "rules": {"action": "ALLOW", "policies": {"allow": {
            "permissions": [{"any": True}],
            "principals": [{"authenticated": {"principal_name": {"exact": f"{TD}/service/{allowed}"}}}]}}}}}
    return {"name": "ingress_mtls", "address": addr("0.0.0.0", port),
            "filter_chains": [{
                "transport_socket": {"name": "envoy.transport_sockets.tls", "typed_config": {
                    "@type": f"{EXT}.transport_sockets.tls.v3.DownstreamTlsContext",
                    "require_client_certificate": True,
                    "common_tls_context": common_tls(me)}},
                "filters": [rbac, tcp_proxy("ingress", "local_service")]}]}

def egress(cluster):
    return {"name": "egress", "address": addr("127.0.0.1", 15002),
            "filter_chains": [{"filters": [tcp_proxy("egress", cluster)]}]}

def static_cluster(name, ip, port, tls=None):
    c = {"name": name, "connect_timeout": "3s", "type": "STATIC",
         "load_assignment": {"cluster_name": name, "endpoints": [{"lb_endpoints": [
             {"endpoint": {"address": addr(ip, port)}}]}]}}
    if tls:
        c["transport_socket"] = {"name": "envoy.transport_sockets.tls", "typed_config": {
            "@type": f"{EXT}.transport_sockets.tls.v3.UpstreamTlsContext", "common_tls_context": tls}}
    return c

SPIRE_AGENT = {"name": "spire_agent", "connect_timeout": "1s", "type": "STATIC",
    "typed_extension_protocol_options": {"envoy.extensions.upstreams.http.v3.HttpProtocolOptions": {
        "@type": f"{EXT}.upstreams.http.v3.HttpProtocolOptions",
        "explicit_http_config": {"http2_protocol_options": {}}}},
    "load_assignment": {"cluster_name": "spire_agent", "endpoints": [{"lb_endpoints": [
        {"endpoint": {"address": {"pipe": {"path": SOCK}}}}]}]}}

SERVICES = {
    "proxy": ([egress("api_mtls")],
              [static_cluster("api_mtls", "10.0.2.10", 8443, common_tls("proxy", "api"))]),
    "api":   ([ingress("api", "proxy", 8443), egress("db_mtls")],
              [static_cluster("local_service", "127.0.0.1", 8080),
               static_cluster("db_mtls", "10.0.3.10", DB_PORT, common_tls("api", "db"))]),
    "db":    ([ingress("db", "api", DB_PORT)],
              [static_cluster("local_service", "127.0.0.1", 5432)]),
}

os.makedirs("identity/envoy", exist_ok=True)
for name, (listeners, clusters) in SERVICES.items():
    cfg = {"node": {"id": name, "cluster": "labzerotrust"},
           "admin": {"address": addr("0.0.0.0", 9901)},
           "static_resources": {"listeners": listeners, "clusters": [SPIRE_AGENT] + clusters}}
    with open(f"identity/envoy/{name}.yaml", "w") as f:
        json.dump(cfg, f, indent=2)
    print("wrote", f"identity/envoy/{name}.yaml")
