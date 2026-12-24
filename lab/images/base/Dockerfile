# lab-base: the common image every lab node starts from (for now).
# Later steps replace some nodes with real services (nginx, postgres, the API).
FROM alpine:3.24.4

RUN apk add --no-cache \
      iproute2 \
      nftables \
      tcpdump \
      nmap \
      socat \
      netcat-openbsd \
      curl \
      openssh-client \
      sshpass \
      postgresql-client

# Keep the container alive; the lab is driven with "docker exec".
CMD ["tail", "-f", "/dev/null"]
