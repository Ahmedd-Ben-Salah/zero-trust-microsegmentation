FROM python:3.11.18-alpine3.23

RUN apk add --no-cache openssh-server tcpdump iproute2 \
 && ssh-keygen -A \
 && adduser -D -s /bin/sh admin \
 && echo "admin:admin" | chpasswd \
 && sed -i -e 's/^#\?AllowTcpForwarding.*/AllowTcpForwarding yes/' \
           -e 's/^#\?PasswordAuthentication.*/PasswordAuthentication yes/' /etc/ssh/sshd_config \
 && /usr/sbin/sshd -t

RUN pip install --no-cache-dir pg8000==1.31.6

COPY app.py /app/app.py
COPY entrypoint.sh /entrypoint.sh
RUN chmod +x /entrypoint.sh

CMD ["/entrypoint.sh"]
