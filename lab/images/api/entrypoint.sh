#!/bin/sh
/usr/sbin/sshd
exec python -u /app/app.py
