import csv
import os

import numpy as np

from detector import AnomalyModel
from features import FEATURES

HERE = os.path.dirname(os.path.abspath(__file__))


def load(path):
    rows = []
    with open(path) as handle:
        for row in csv.DictReader(handle):
            rows.append([float(row[name]) for name in FEATURES])
    return np.asarray(rows, dtype=float)


def main():
    normal = load(os.path.join(HERE, "data", "normal.csv"))
    rng = np.random.default_rng(7)
    index = rng.permutation(len(normal))
    cut = int(len(normal) * 0.8)
    train, val = normal[index[:cut]], normal[index[cut:]]
    model = AnomalyModel.fit(train, FEATURES)
    false_positives = sum(model.is_anomaly(x) for x in val)
    path = os.path.join(HERE, "model.json")
    model.save(path)
    print(f"trained on {len(train)} normal samples")
    print(f"threshold = {model.threshold:.3f}")
    print(f"validation false-positive rate = {false_positives}/{len(val)} "
          f"({100.0 * false_positives / len(val):.2f}%)")
    print("model saved to", path)


if __name__ == "__main__":
    main()
