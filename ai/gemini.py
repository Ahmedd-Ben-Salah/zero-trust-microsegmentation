import json
import os
import urllib.request

ENDPOINT = (
    "https://generativelanguage.googleapis.com/v1beta/models/"
    "gemini-2.0-flash:generateContent"
)


def _fallback(incident):
    kind = incident["class"]
    top = ", ".join(f"{k}={v:+.1f}σ" for k, v in incident["top"])
    if kind == "ddos":
        reading = (
            "Volume anormal de connexions et de paquets rejetes par le routeur : "
            "attaque par deni de service probable."
        )
    elif kind == "identity":
        reading = (
            "Hausse des refus d'identite (RBAC) et des connexions sans certificat : "
            "tentative d'acces avec une identite invalide ou absente."
        )
    else:
        reading = "Ecart significatif par rapport au trafic de reference."
    return (
        f"Incident {kind} (score {incident['score']:.1f} > seuil {incident['threshold']:.1f}).\n"
        f"Signaux dominants : {top}.\n"
        f"{reading}\n"
        f"Action proposee : {incident['action']['label']}."
    )


def explain(incident):
    key = os.environ.get("GEMINI_API_KEY")
    if not key:
        return _fallback(incident)
    prompt = (
        "Tu es un agent de securite reseau pour un laboratoire Zero Trust. "
        "A partir de ces signaux, redige en trois phrases maximum un diagnostic en francais "
        "et confirme l'action proposee.\n"
        f"Donnees : {json.dumps(incident, ensure_ascii=False)}"
    )
    body = json.dumps({"contents": [{"parts": [{"text": prompt}]}]}).encode()
    request = urllib.request.Request(
        ENDPOINT + "?key=" + key,
        data=body,
        headers={"Content-Type": "application/json"},
    )
    try:
        with urllib.request.urlopen(request, timeout=8.0) as response:
            payload = json.load(response)
        return payload["candidates"][0]["content"]["parts"][0]["text"].strip()
    except Exception:
        return _fallback(incident)
