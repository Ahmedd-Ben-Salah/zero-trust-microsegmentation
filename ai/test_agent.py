import os
import sys

from agent import build_incident
from detector import AnomalyModel
from train import load

HERE = os.path.dirname(os.path.abspath(__file__))


def detection_rate(model, rows):
    return sum(model.is_anomaly(x) for x in rows) / len(rows)


def dominant_class(model, rows):
    counts = {}
    for x in rows:
        incident = build_incident(model, x, {})
        counts[incident["class"]] = counts.get(incident["class"], 0) + 1
    return max(counts, key=counts.get)


def main():
    model = AnomalyModel.load(os.path.join(HERE, "model.json"))
    normal = load(os.path.join(HERE, "data", "normal.csv"))
    ddos = load(os.path.join(HERE, "data", "attack-ddos.csv"))
    identity = load(os.path.join(HERE, "data", "attack-identity.csv"))

    fp = detection_rate(model, normal)
    ddos_recall = detection_rate(model, ddos)
    identity_recall = detection_rate(model, identity)
    ddos_class = dominant_class(model, ddos)
    identity_class = dominant_class(model, identity)

    print(f"false-positive rate (normal)      : {100 * fp:.2f}%")
    print(f"detection rate (ddos)             : {100 * ddos_recall:.2f}%")
    print(f"detection rate (identity)         : {100 * identity_recall:.2f}%")
    print(f"ddos samples classified as        : {ddos_class}")
    print(f"identity samples classified as    : {identity_class}")

    checks = [
        ("low false positives", fp <= 0.03),
        ("ddos fully detected", ddos_recall >= 0.98),
        ("identity fully detected", identity_recall >= 0.98),
        ("ddos correctly classified", ddos_class == "ddos"),
        ("identity correctly classified", identity_class == "identity"),
    ]
    ok = True
    for label, passed in checks:
        print(f"  [{'OK' if passed else 'FAIL'}] {label}")
        ok = ok and passed
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
