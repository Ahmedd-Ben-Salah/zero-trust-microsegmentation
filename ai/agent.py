import argparse
import os
import subprocess
import time

from collect import from_prometheus, replay
from detector import AnomalyModel
from features import GROUPS
from gemini import explain

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)

ACTIONS = {
    "ddos": {
        "label": "activer la limitation de debit anti-DDoS sur le routeur",
        "command": [
            "bash", os.path.join(ROOT, "lab", "router-ratelimit.sh"), "on",
        ],
    },
    "identity": {
        "label": "revoquer l'identite suspecte et journaliser l'incident",
        "command": [
            "bash", os.path.join(ROOT, "identity", "revoke.sh"),
        ],
    },
}


def classify(deviations):
    best = None
    best_score = 0.0
    for name, feats in GROUPS.items():
        score = sum(max(0.0, deviations[f]) for f in feats)
        if score > best_score:
            best_score = score
            best = name
    ordered = sorted(deviations.items(), key=lambda kv: kv[1], reverse=True)
    return best or "unknown", ordered[:3]


def build_incident(model, vector, detail):
    deviations = model.deviations(vector)
    kind, top = classify(deviations)
    return {
        "class": kind,
        "score": model.score(vector),
        "threshold": model.threshold,
        "top": top,
        "metrics": {k: v for k, v in detail.items() if k != "label"},
        "action": ACTIONS.get(kind, {"label": "alerter un operateur", "command": None}),
    }


def apply_action(incident, auto):
    command = incident["action"]["command"]
    if command is None:
        return "aucune action automatique"
    if not auto:
        answer = input("  appliquer cette action ? [y/N] ").strip().lower()
        if answer != "y":
            return "refusee par l'operateur"
    result = subprocess.run(command, cwd=ROOT, capture_output=True, text=True)
    return "appliquee" if result.returncode == 0 else f"echec ({result.returncode})"


def report(incident):
    print(f"[ALERTE] classe={incident['class']} "
          f"score={incident['score']:.1f} seuil={incident['threshold']:.1f}")
    print("  " + explain(incident).replace("\n", "\n  "))


def run(args):
    model = AnomalyModel.load(args.model)
    cooldown = 0
    if args.source == "replay":
        stream = replay(args.trace)
    else:
        stream = None
    seen = 0
    while True:
        if stream is not None:
            item = next(stream, None)
            if item is None:
                break
            vector, detail = item
        else:
            vector, detail = from_prometheus(args.prom)
        seen += 1
        if model.is_anomaly(vector) and cooldown == 0:
            incident = build_incident(model, vector, detail)
            report(incident)
            if args.act:
                print("  ->", apply_action(incident, args.auto))
            cooldown = args.cooldown
        elif cooldown > 0:
            cooldown -= 1
        if args.limit and seen >= args.limit:
            break
        if stream is None:
            time.sleep(args.interval)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--source", choices=["replay", "prometheus"], default="replay")
    parser.add_argument("--trace", default=os.path.join(HERE, "data", "attack-ddos.csv"))
    parser.add_argument("--prom", default="http://10.0.9.20:9090")
    parser.add_argument("--model", default=os.path.join(HERE, "model.json"))
    parser.add_argument("--interval", type=float, default=5.0)
    parser.add_argument("--cooldown", type=int, default=3)
    parser.add_argument("--limit", type=int, default=0)
    parser.add_argument("--act", action="store_true")
    parser.add_argument("--auto", action="store_true")
    run(parser.parse_args())


if __name__ == "__main__":
    main()
