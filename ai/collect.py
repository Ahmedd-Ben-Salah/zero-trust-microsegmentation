import csv
import json
import urllib.parse
import urllib.request

from features import FEATURES, QUERIES


def from_prometheus(base_url, timeout=5.0):
    vector = []
    detail = {}
    for name in FEATURES:
        query = QUERIES[name]
        url = base_url.rstrip("/") + "/api/v1/query?" + urllib.parse.urlencode({"query": query})
        with urllib.request.urlopen(url, timeout=timeout) as response:
            payload = json.load(response)
        value = 0.0
        result = payload.get("data", {}).get("result", [])
        if result:
            value = float(result[0]["value"][1])
        vector.append(value)
        detail[name] = value
    return vector, detail


def replay(path):
    with open(path) as handle:
        reader = csv.DictReader(handle)
        for row in reader:
            vector = [float(row[name]) for name in FEATURES]
            detail = {name: float(row[name]) for name in FEATURES}
            detail["label"] = row.get("label", "")
            yield vector, detail
