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
        curl

WORKDIR /usr/src/openfortivpn
RUN curl -fLsS "https://github.com/adrienverge/openfortivpn/archive/refs/heads/tun.tar.gz" \
        | tar xz --strip-components 1 \
    # io.c includes <net/if_ppp.h> (glibc-only; musl has no such header)
    # when configure finds <linux/if_ppp.h>. The PPP_* constants it
    # needs are in <linux/ppp_defs.h> from linux-headers.
    && sed -i 's|#include <net/if_ppp.h>|#include <linux/ppp_defs.h>|' src/io.c \
    # io.c also relied on glibc's net/if_ppp.h transitively providing
    # ioctl()/SIOCADDRT/struct rtentry; include them explicitly.
    && sed -i 's|#include <string.h>|#include <string.h>\n#include <sys/ioctl.h>\n#include <net/route.h>|' src/io.c
RUN aclocal && autoconf && automake --add-missing
RUN ./configure --prefix=/usr --sysconfdir=/etc
RUN make V=1
RUN make install DESTDIR=/out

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
