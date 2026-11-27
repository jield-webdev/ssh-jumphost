FROM alpine:3.23

RUN apk add --no-cache openssh-server ca-certificates busybox-extras \
    && passwd -d root \
    && mkdir -p /run/sshd /srv/health \
    && printf 'ok\n' > /srv/health/index.html

COPY sshd_config /etc/ssh/sshd_config
COPY start.sh /usr/local/bin/start-jumphost
RUN chmod 755 /usr/local/bin/start-jumphost

# HTTP is for App Service readiness only. SSH stays internal to App Service.
EXPOSE 8080 2222
ENTRYPOINT ["/usr/local/bin/start-jumphost"]
