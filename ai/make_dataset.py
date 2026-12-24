import csv
import os

import numpy as np

from features import FEATURES

HERE = os.path.dirname(os.path.abspath(__file__))
DATA = os.path.join(HERE, "data")


def _clip(values):
    return [max(0.0, v) for v in values]


def _normal(n, rng):
    return [_clip([
        rng.normal(0.02, 0.02),
        rng.normal(0.0, 0.01),
        rng.normal(0.3, 0.2),
        rng.normal(10.0, 2.0),
        rng.normal(4.0, 1.2),
    ]) for _ in range(n)]


def _ddos(n, rng):
    return [_clip([
        rng.normal(0.05, 0.03),
        rng.normal(0.02, 0.02),
        rng.normal(85.0, 20.0),
        rng.normal(140.0, 30.0),
        rng.normal(42.0, 12.0),
    ]) for _ in range(n)]


def _identity(n, rng):
    return [_clip([
        rng.normal(6.0, 1.5),
        rng.normal(4.0, 1.2),
        rng.normal(1.2, 0.6),
        rng.normal(12.0, 2.5),
        rng.normal(5.0, 1.5),
    ]) for _ in range(n)]


def _write(name, rows, label):
    os.makedirs(DATA, exist_ok=True)
    path = os.path.join(DATA, name)
    with open(path, "w", newline="") as handle:
        writer = csv.writer(handle)
        writer.writerow(FEATURES + ["label"])
        for row in rows:
            writer.writerow([round(v, 4) for v in row] + [label])
    return path


def main():
    rng = np.random.default_rng(20261130)
    _write("normal.csv", _normal(2000, rng), "normal")
    _write("attack-ddos.csv", _ddos(200, rng), "ddos")
    _write("attack-identity.csv", _identity(200, rng), "identity")
    print("datasets written to", DATA)


if __name__ == "__main__":
    main()
