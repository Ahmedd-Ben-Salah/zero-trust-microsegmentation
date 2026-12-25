import json

import numpy as np


class AnomalyModel:
    def __init__(self, mean, cov, threshold, features):
        self.features = list(features)
        self.mean = np.asarray(mean, dtype=float)
        self.cov = np.asarray(cov, dtype=float)
        self.threshold = float(threshold)
        self._inv = np.linalg.pinv(self.cov)
        self._std = np.sqrt(np.clip(np.diag(self.cov), 1e-12, None))

    @classmethod
    def fit(cls, x, features, quantile=0.995, margin=1.2):
        x = np.asarray(x, dtype=float)
        mean = x.mean(axis=0)
        cov = np.cov(x, rowvar=False) + np.eye(x.shape[1]) * 1e-6
        inv = np.linalg.pinv(cov)
        scores = np.array([cls._maha(row, mean, inv) for row in x])
        threshold = float(np.quantile(scores, quantile) * margin)
        return cls(mean, cov, threshold, features)

    @staticmethod
    def _maha(x, mean, inv):
        delta = np.asarray(x, dtype=float) - mean
        return float(np.sqrt(max(delta @ inv @ delta, 0.0)))

    def score(self, x):
        return self._maha(x, self.mean, self._inv)

    def is_anomaly(self, x):
        return self.score(x) > self.threshold

    def deviations(self, x):
        z = (np.asarray(x, dtype=float) - self.mean) / self._std
        return {f: float(v) for f, v in zip(self.features, z)}

    def save(self, path):
        with open(path, "w") as handle:
            json.dump({
                "features": self.features,
                "mean": self.mean.tolist(),
                "cov": self.cov.tolist(),
                "threshold": self.threshold,
            }, handle, indent=2)

    @classmethod
    def load(cls, path):
        with open(path) as handle:
            obj = json.load(handle)
        return cls(obj["mean"], obj["cov"], obj["threshold"], obj["features"])
