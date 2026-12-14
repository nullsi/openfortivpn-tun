# openfortivpn (tun branch, internal PPP over a TUN device — no pppd)
# + socat port forwarding, based on jeffre/openfortivpn-haproxy.
# linux/amd64 and linux/arm64.
FROM alpine:latest AS builder

RUN apk add --no-cache \
        automake \
        autoconf \
        gcc \
        g++ \
        make \
        pkgconf \
        linux-headers \
        openssl-dev \
        ca-certificates \
        curl \
    && mkdir -p /usr/src/openfortivpn \
    && cd /usr/src/openfortivpn \
    && curl -Ls "https://github.com/adrienverge/openfortivpn/archive/refs/heads/tun.tar.gz" \
        | tar xz --strip-components 1 \
    && aclocal \
    && autoconf \
    && automake --add-missing \
    && ./configure --prefix=/usr --sysconfdir=/etc \
    && make \
    && make install DESTDIR=/out

FROM alpine:latest

# No ppp package: --tun=1 uses openfortivpn's internal PPP code.
RUN apk add --no-cache \
        ca-certificates \
        openssl \
        socat \
        iproute2

COPY --from=builder /out/usr/bin/openfortivpn /usr/bin/openfortivpn
COPY docker-entrypoint.sh /usr/bin/docker-entrypoint.sh
# Don't rely on the build context preserving the executable bit
# (e.g. a GitHub snapshot push drops file modes).
RUN chmod +x /usr/bin/docker-entrypoint.sh

ENTRYPOINT ["docker-entrypoint.sh"]
CMD ["openfortivpn"]
