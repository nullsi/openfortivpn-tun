# openfortivpn-tun

Docker image that proxies traffic across a Fortinet VPN to remote hosts,
using [openfortivpn](https://github.com/adrienverge/openfortivpn/tree/tun)
with its experimental `--tun=1` mode (internal PPP code over a TUN device,
**no pppd / no `/dev/ppp`**) and [socat](http://www.dest-unreach.org/socat/)
for port forwarding. Based on
[jeffre/openfortivpn-haproxy](https://github.com/jeffre/openfortivpn-haproxy).

linux/amd64 and linux/arm64.

## Build

```sh
docker build -t openfortivpn-tun:latest .
```

The openfortivpn source is the current head of the `tun` branch
(`archive/refs/heads/tun.tar.gz`), so builds are not reproducible
across upstream changes.

## Run

Forwarded ports are configured with environment variables whose names
start with `PORT_FORWARD` (or `REMOTE_ADDR`), each one of:

* `REMOTE_HOST:REMOTE_PORT` (local port defaults to 1111)
* `LOCAL_PORT:REMOTE_HOST:REMOTE_PORT`
* `PROTOCOL:REMOTE_HOST:REMOTE_PORT` (local port defaults to 1111)
* `PROTOCOL:LOCAL_PORT:REMOTE_HOST:REMOTE_PORT` (`tcp` default, or `udp`;
  UDP forwards are IPv4)

An unrecognized value, a port outside 1–65535, or two forwards on the
same local port is a startup error — the container exits instead of
coming up with a forward silently missing.

openfortivpn options are passed as container arguments (or mount a config
at `/etc/openfortivpn/config`). `--tun=1` is added automatically unless
you pass `--tun` yourself.

```sh
docker run --rm -it \
    --device=/dev/net/tun \
    --cap-add=NET_ADMIN \
    -p 127.0.0.1:3389:3389 \
    -p 127.0.0.1:2222:2222 \
    -e PORT_FORWARD1="3389:10.0.0.1:3389" \
    -e PORT_FORWARD2="2222:10.0.0.2:22" \
    openfortivpn-tun:latest \
    fortinet.example.com:8443 \
    --username=foo
```

Once connected, `rdp://127.0.0.1` and `ssh -p 2222 localhost` reach the
remote hosts through the VPN.

Or with Docker Compose — edit `compose.yaml`, then:

```sh
docker compose up --build
```

## Examples

### Expose a remote RDP service

```sh
docker run --rm -it \
    --device=/dev/net/tun \
    --cap-add=NET_ADMIN \
    -p 127.0.0.1:3389:3389 \
    -e PORT_FORWARD="3389:10.0.0.1:3389" \
    ghcr.io/nullsi/openfortivpn-tun:latest \
    fortinet.example.com:8443 \
    --username=foo
```

Once connected, `rdp://127.0.0.1` will be accessible. Omit
`--password=...` as above and you will be prompted for it; add
`--otp=...` or `--realm=...` if your server requires them.

### Expose 2 remote services (RDP, SSH)

```sh
docker run --rm -it \
    --device=/dev/net/tun \
    --cap-add=NET_ADMIN \
    -p 127.0.0.1:3389:1111 \
    -e PORT_FORWARD1="1111:10.0.0.1:3389" \
    -p 127.0.0.1:2222:2222 \
    -e PORT_FORWARD2="2222:10.0.0.2:22" \
    ghcr.io/nullsi/openfortivpn-tun:latest \
    fortinet.example.com:8443 \
    --username=foo
```

Once connected, `rdp://localhost:3389` and `ssh -p 2222 localhost`
will both be accessible.

### Use both a config file and command-line parameters

Contents of `./config`:

```txt
host = fortinet.example.com
port = 8443
username = foo
```

```sh
docker run --rm -it \
    --device=/dev/net/tun \
    --cap-add=NET_ADMIN \
    -p "127.0.0.1:1111:1111" \
    -e PORT_FORWARD="1111:10.0.0.1:3389" \
    -v "$(pwd)/config:/etc/openfortivpn/config" \
    ghcr.io/nullsi/openfortivpn-tun:latest
```

### Running on Windows / macOS with Docker Desktop

Docker Desktop runs containers in a Linux VM, so `/dev/net/tun` refers
to the VM's device, not a host path. If passing the device through is
rejected, use `--privileged` instead:

```sh
docker run --rm -it \
    --privileged \
    -p "127.0.0.1:1111:1111" \
    -e PORT_FORWARD="1111:10.0.0.1:3389" \
    ghcr.io/nullsi/openfortivpn-tun:latest \
    fortinet.example.com:8443 \
    --username=foo
```

Notes:

* The host kernel needs the `tun` module (`/dev/net/tun` present).
* Windows with Docker Desktop works: containers run in a Linux VM, so
  `/dev/net/tun` refers to the VM's device, and forwarded ports publish
  to Windows `localhost`. If Compose rejects the `devices` entry,
  replace `devices` + `cap_add` with `privileged: true`. Only the
  forwarded ports reach the VPN; Windows itself gets no VPN routes/DNS.
* socat listeners start before the tunnel is up; connections attempted
  early fail and can simply be retried. Hostnames are resolved per
  connection, i.e. through the VPN once it is up.

## Acknowledgements

This image is based on the work of:

* [adrienverge/openfortivpn](https://github.com/adrienverge/openfortivpn)
  (GPL-3.0) — specifically its
  [`tun` branch](https://github.com/adrienverge/openfortivpn/tree/tun),
  which adds the experimental `--tun=1` mode with internal PPP code over
  a TUN device, removing the need for pppd.
* [jeffre/openfortivpn-haproxy](https://github.com/jeffre/openfortivpn-haproxy)
  (MIT) — the original Docker image and entrypoint this one is adapted
  from, including the `PORT_FORWARD*` socat forwarding scheme.
