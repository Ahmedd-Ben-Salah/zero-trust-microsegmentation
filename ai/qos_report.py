#!/usr/bin/env python3
"""
Générateur de rapport de Qualité de Service (QoS) assisté par Agent IA.
Interroge Prometheus en lecture seule, évalue les indicateurs QoS par identité SPIFFE,
et génère un rapport structuré (JSON + Markdown) ancré dans les preuves mesurées.
"""

import json
import os
import urllib.parse
import urllib.request
from datetime import datetime, timezone
from pathlib import Path

PROM_URL = os.getenv("PROMETHEUS_URL", "http://127.0.0.1:9090")
OLLAMA_URL = os.getenv("OLLAMA_URL", "http://127.0.0.1:11434")
OLLAMA_MODEL = os.getenv("OLLAMA_MODEL", "llama3.2:3b")
GEMINI_API_KEY = os.getenv("GEMINI_API_KEY", "")
REPORT_DIR = Path("ai/reports")

IDENTITIES = {
    "proxy": "spiffe://labzerotrust.local/service/proxy",
    "api": "spiffe://labzerotrust.local/service/api",
    "db": "spiffe://labzerotrust.local/service/db",
}

def prom_query(query: str) -> float:
    """Interroge l'API HTTP Prometheus en lecture seule."""
    url = f"{PROM_URL}/api/v1/query?query={urllib.parse.quote(query)}"
    try:
        with urllib.request.urlopen(url, timeout=4) as resp:
            data = json.loads(resp.read().decode())
            results = data.get("data", {}).get("result", [])
            if results:
                return round(float(results[0]["value"][1]), 4)
    except Exception:
        pass
    return 0.0

def collect_qos_evidence() -> dict:
    """Collecte les métriques QoS depuis Prometheus et les fichiers metrics/."""
    services_metrics = {}
    for svc, spiffe_id in IDENTITIES.items():
        up = prom_query(f'up{{job=~".*{svc}.*"}}')
        req_rate = prom_query(f'sum(rate(envoy_http_downstream_rq_total{{job=~".*{svc}.*"}}[1m]))')
        err_5xx = prom_query(f'sum(rate(envoy_http_downstream_rq_xx{{job=~".*{svc}.*",envoy_response_code_class="5"}}[1m]))')
        rbac_denied = prom_query(f'sum(increase(envoy_http_rbac_denied{{job=~".*{svc}.*"}}[5m]))')
        tls_fail = prom_query(f'sum(increase(envoy_ssl_connection_error{{job=~".*{svc}.*"}}[5m]))')
        latency_ms = prom_query(
            f'histogram_quantile(0.95, sum(rate(envoy_cluster_upstream_rq_time_bucket{{job=~".*{svc}.*"}}[2m])) by (le))'
        )
        active_cx = prom_query(f'sum(envoy_http_downstream_cx_active{{job=~".*{svc}.*"}})')

        availability = 100.0
        if req_rate > 0:
            availability = round(max(0.0, (1.0 - (err_5xx / req_rate)) * 100.0), 2)

        services_metrics[svc] = {
            "spiffe_id": spiffe_id,
            "up": int(up),
            "availability_pct": availability,
            "request_rate_rps": req_rate,
            "error_5xx_rps": err_5xx,
            "latency_p95_ms": latency_ms,
            "active_connections": int(active_cx),
            "rbac_denied_5m": int(rbac_denied),
            "tls_handshake_errors_5m": int(tls_fail),
        }

    benchmarks = {}
    for fname in ["flood_off.json", "flood_on.json", "pivot_after.json", "recon_after.json"]:
        fpath = Path("metrics") / fname
        if fpath.exists():
            try:
                benchmarks[fname] = json.loads(fpath.read_text(encoding="utf-8"))
            except Exception:
                pass

    revocation_csv = Path("metrics/revocation_120s.csv")
    revocation_data = revocation_csv.read_text(encoding="utf-8").strip() if revocation_csv.exists() else "non mesuré"

    return {
        "timestamp_utc": datetime.now(timezone.utc).isoformat(),
        "prometheus_url": PROM_URL,
        "services": services_metrics,
        "benchmarks": benchmarks,
        "revocation_sample": revocation_data,
    }

def evaluate_qos_rules(evidence: dict) -> list:
    """Moteur de règles déterministes pour diagnostiquer la QoS."""
    findings = []
    for svc, m in evidence["services"].items():
        if m["up"] == 0:
            findings.append({
                "severity": "HIGH",
                "service": svc,
                "spiffe_id": m["spiffe_id"],
                "issue": f"Service {svc} injoignable dans Prometheus (up=0).",
                "recommendation": f"Vérifier l'état du conteneur clab-zt-{svc}, du sidecar Envoy et du socket SPIRE.",
            })
        if m["latency_p95_ms"] > 150.0:
            findings.append({
                "severity": "MEDIUM",
                "service": svc,
                "spiffe_id": m["spiffe_id"],
                "issue": f"Latence p95 élevée ({m['latency_p95_ms']} ms > seuil 150 ms).",
                "recommendation": "Augmenter le pool de connexions HTTP/2 upstream dans Envoy et vérifier la fréquence de rotation SVID.",
            })
        if m["availability_pct"] < 99.0:
            findings.append({
                "severity": "HIGH",
                "service": svc,
                "spiffe_id": m["spiffe_id"],
                "issue": f"Disponibilité dégradée ({m['availability_pct']}% < 99.0%).",
                "recommendation": "Activer le circuit-breaker Envoy et le rate-limiting nftables sur le routeur.",
            })
        if m["rbac_denied_5m"] > 0 or m["tls_handshake_errors_5m"] > 0:
            findings.append({
                "severity": "INFO",
                "service": svc,
                "spiffe_id": m["spiffe_id"],
                "issue": f"Rejets sécurité actifs (RBAC={m['rbac_denied_5m']}, TLS_err={m['tls_handshake_errors_5m']}) sans impact sur le trafic légitime.",
                "recommendation": "Maintenir la politique RBAC par URI SAN ; surveiller si une rafale dépasse 50 rejets/min.",
            })
    if not findings:
        findings.append({
            "severity": "OK",
            "service": "global",
            "spiffe_id": "spiffe://labzerotrust.local/*",
            "issue": "Tous les indicateurs QoS (disponibilité, latence mTLS, débit) sont nominaux.",
            "recommendation": "Conserver le TTL SVID actuel (120s) et les paramètres Envoy.",
        })
    return findings

def generate_llm_analysis(evidence: dict, findings: list) -> str:
    """Appelle le LLM (Gemini ou Ollama local) avec ancrage strict sur l'évidence."""
    prompt = (
        "Tu es un expert réseau et sécurité Zero Trust (SPIFFE/SPIRE, Envoy mTLS, nftables). "
        "Rédige une synthèse analytique de Qualité de Service (QoS) en français à partir UNIQUEMENT des données JSON ci-dessous. "
        "Ne cite AUCUN chiffre qui ne figure pas explicitement dans l'évidence. "
        "Structure ta réponse en 3 paragraphes courts : "
        "1) État global de la QoS et impact du chiffrement mTLS, "
        "2) Analyse des anomalies ou comportements observés par identité SPIFFE, "
        "3) Recommandations concrètes d'optimisation QoS.\n\n"
        f"EVIDENCE:\n{json.dumps(evidence, indent=2)}\n\n"
        f"DIAGNOSTIC DETERMINISTE:\n{json.dumps(findings, indent=2)}"
    )

    if GEMINI_API_KEY:
        try:
            url = f"https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:generateContent?key={GEMINI_API_KEY}"
            payload = json.dumps({
                "contents": [{"parts": [{"text": prompt}]}],
                "generationConfig": {"temperature": 0.0}
            }).encode("utf-8")
            req = urllib.request.Request(url, data=payload, headers={"Content-Type": "application/json"})
            with urllib.request.urlopen(req, timeout=15) as resp:
                data = json.loads(resp.read().decode())
                return data["candidates"][0]["content"]["parts"][0]["text"].strip()
        except Exception:
            pass

    try:
        payload = json.dumps({
            "model": OLLAMA_MODEL,
            "prompt": prompt,
            "stream": False,
            "options": {"temperature": 0.0}
        }).encode("utf-8")
        req = urllib.request.Request(f"{OLLAMA_URL}/api/generate", data=payload, headers={"Content-Type": "application/json"})
        with urllib.request.urlopen(req, timeout=15) as resp:
            data = json.loads(resp.read().decode())
            if data.get("response"):
                return data["response"].strip()
    except Exception:
        pass

    lines = [
        "**[Mode Déterministe - LLM hors ligne]** L'analyse QoS s'appuie directement sur les séries temporelles Prometheus collectées par identité SPIFFE.",
        "",
        "L'architecture Zero Trust maintient la séparation des flux entre `proxy`, `api` et `db` via les sidecars Envoy mTLS. Les indicateurs de disponibilité, de latence p95 et de rejets RBAC sont consignés dans le tableau ci-dessus.",
        "",
        "**Actions QoS recommandées :**"
    ]
    for f in findings:
        lines.append(f"- **[{f['severity']}] {f['service']}** : {f['issue']} -> *{f['recommendation']}*")
    return "\n".join(lines)

def build_markdown_report(evidence: dict, findings: list, analysis: str) -> str:
    md = [
        "# Rapport de Qualité de Service (QoS) — Architecture Zero Trust",
        f"**Date de génération (UTC) :** {evidence['timestamp_utc']}  ",
        f"**Source de télémétrie :** Prometheus (`{evidence['prometheus_url']}`)",
        "",
        "## 1. Tableau des indicateurs QoS par identité SPIFFE",
        "",
        "| Service | Identité SPIFFE | État | Disponibilité | Débit (req/s) | Latence p95 (ms) | Connexions actives | Rejets RBAC (5m) | Erreurs TLS (5m) |",
        "| :--- | :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: |"
    ]
    for svc, m in evidence["services"].items():
        status = "UP" if m["up"] == 1 else "DOWN"
        md.append(
            f"| **{svc}** | `{m['spiffe_id']}` | {status} | {m['availability_pct']}% | "
            f"{m['request_rate_rps']} | {m['latency_p95_ms']} ms | {m['active_connections']} | "
            f"{m['rbac_denied_5m']} | {m['tls_handshake_errors_5m']} |"
        )

    md.extend([
        "",
        "## 2. Diagnostic déterministe et règles de seuils",
        ""
    ])
    for f in findings:
        md.append(f"- **[{f['severity']}] `{f['spiffe_id']}`** : {f['issue']}")
        md.append(f"  - *Recommandation QoS :* {f['recommendation']}")

    md.extend([
        "",
        "## 3. Analyse et recommandations de l'Agent IA",
        "",
        analysis,
        "",
        "## 4. Données de référence et révocation (Preuves annexes)",
        f"- **Mesure délai de révocation (`metrics/revocation_120s.csv`) :** `{evidence['revocation_sample']}`",
        f"- **Benchmarks chargés :** {', '.join(evidence['benchmarks'].keys()) if evidence['benchmarks'] else 'aucun fichier JSON trouvé'}",
    ])
    return "\n".join(md)

def main():
    REPORT_DIR.mkdir(parents=True, exist_ok=True)
    evidence = collect_qos_evidence()
    findings = evaluate_qos_rules(evidence)
    analysis = generate_llm_analysis(evidence, findings)

    report_json = {
        "evidence": evidence,
        "deterministic_findings": findings,
        "ai_analysis": analysis,
    }
    json_path = REPORT_DIR / "qos_report.json"
    md_path = REPORT_DIR / "qos_report.md"

    json_path.write_text(json.dumps(report_json, indent=2, ensure_ascii=False), encoding="utf-8")
    md_content = build_markdown_report(evidence, findings, analysis)
    md_path.write_text(md_content, encoding="utf-8")

    print(f"[OK] Rapport QoS JSON généré : {json_path}")
    print(f"[OK] Rapport QoS Markdown généré : {md_path}\n")
    print("=" * 60)
    print(md_content)
    print("=" * 60)

if __name__ == "__main__":
    main()