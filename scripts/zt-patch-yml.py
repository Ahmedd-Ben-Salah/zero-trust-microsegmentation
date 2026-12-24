#!/usr/bin/env python3
"""Point nginx/api/db of lab/zerotrust.clab.yml at the Zero-Trust files. Safe to run twice."""
p = "lab/zerotrust.clab.yml"
s = open(p).read()

def sub(old, new, label):
    global s
    if new in s:
        print("already done:", label)
        return
    assert old in s, "anchor not found for: " + label
    s = s.replace(old, new, 1)
    print("patched:", label)

sub("nginx/default.conf:/etc/nginx/conf.d/default.conf:ro",
    "nginx/default-zt.conf:/etc/nginx/conf.d/default.conf:ro", "nginx talks to its Envoy")
sub("      image: lab-api:0.1\n",
    "      image: lab-api:0.1\n      binds:\n        - images/api/app-zt.py:/app/app.py:ro\n", "api listens on 127.0.0.1")
sub("        DB_HOST: 10.0.3.10\n",
    "        DB_HOST: 127.0.0.1\n        DB_PORT: \"15002\"\n", "api reaches the db through its Envoy")
sub("      image: postgres:18.7-alpine3.24\n",
    "      image: postgres:18.7-alpine3.24\n      cmd: postgres -c listen_addresses=127.0.0.1\n", "postgres listens on 127.0.0.1")
open(p, "w").write(s)
