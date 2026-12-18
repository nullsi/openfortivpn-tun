#!/bin/sh
# Based on jeffre/openfortivpn-haproxy's entrypoint, adapted for TUN:
# no /dev/ppp, no pppd ip-up hook. socat listeners start immediately;
# each connection is resolved/connected on demand, so forwards made
# before the tunnel is up simply fail until it is.
set -e

if [ "$ENTRYDEBUG" = "TRUE" ]; then
  set -v
fi

die() {
  printf 'docker-entrypoint: %s\n' "$*" >&2
  exit 1
}

# Ensure the tun device node exists (host must still pass it through
# with --device=/dev/net/tun, or run --privileged).
mkdir -p /dev/net
[ -c /dev/net/tun ] || mknod /dev/net/tun c 10 200

# PORT_FORWARD* / REMOTE_ADDR* env vars:
#   REMOTE_HOST:REMOTE_PORT
#   LOCAL_PORT:REMOTE_HOST:REMOTE_PORT
#   PROTOCOL:REMOTE_HOST:REMOTE_PORT            (local port 1111)
#   PROTOCOL:LOCAL_PORT:REMOTE_HOST:REMOTE_PORT (PROTOCOL = tcp|udp)
# An unrecognized value is a startup error, never silently ignored:
# a typo must not leave the VPN up with the forward missing.
#
# normalize_port sets PORT to the decimal value without leading zeros,
# or returns 1. socat/getaddrinfo silently wrap ports above 65535
# (99999 listens on 34463) and treat 0 as a random ephemeral port,
# so the range is checked here.
normalize_port() {
  case "$1" in
    ''|*[!0-9]*) return 1 ;;
  esac
  PORT=$1
  while [ "${#PORT}" -gt 1 ]; do
    case "$PORT" in
      0*) PORT=${PORT#0} ;;
      *) break ;;
    esac
  done
  [ "${#PORT}" -le 5 ] && [ "$PORT" -ge 1 ] && [ "$PORT" -le 65535 ]
}

seen=" "
pids=""
for name in $(env | cut -d= -f1); do
  case "$name" in
    PORT_FORWARD*|REMOTE_ADDR*) ;;
    *) continue ;;
  esac
  # Only plain shell-safe names can be read back indirectly.
  case "$name" in
    *[!A-Za-z0-9_]*) die "unrecognized environment variable name: $name" ;;
  esac
  eval "forward=\${$name-}"
  [ -n "$forward" ] || continue

  rest=$forward
  PROTOCOL=tcp
  case "$rest" in
    tcp:*|udp:*)
      PROTOCOL=${rest%%:*}
      rest=${rest#*:}
      ;;
  esac
  case "$rest" in
    *:*:*:*)
      die "$name=\"$forward\": too many fields" ;;
    *:*:*)
      LOCAL_PORT=${rest%%:*}
      rest=${rest#*:}
      REMOTE_HOST=${rest%%:*}
      REMOTE_PORT=${rest#*:}
      ;;
    *:*)
      LOCAL_PORT=1111
      REMOTE_HOST=${rest%%:*}
      REMOTE_PORT=${rest#*:}
      ;;
    *)
      die "$name=\"$forward\": expected [PROTOCOL:][LOCAL_PORT:]REMOTE_HOST:REMOTE_PORT" ;;
  esac
  case "$REMOTE_HOST" in
    ''|*[!A-Za-z0-9._-]*)
      die "$name=\"$forward\": bad remote host \"$REMOTE_HOST\"" ;;
  esac
  normalize_port "$LOCAL_PORT" ||
    die "$name=\"$forward\": local port \"$LOCAL_PORT\" is not in 1-65535"
  LOCAL_PORT=$PORT
  normalize_port "$REMOTE_PORT" ||
    die "$name=\"$forward\": remote port \"$REMOTE_PORT\" is not in 1-65535"
  REMOTE_PORT=$PORT
  case "$seen" in
    *" $PROTOCOL:$LOCAL_PORT "*)
      die "$name=\"$forward\": $PROTOCOL local port $LOCAL_PORT is already forwarded" ;;
  esac
  seen="$seen$PROTOCOL:$LOCAL_PORT "

  echo "forwarding ${PROTOCOL} :${LOCAL_PORT} -> ${REMOTE_HOST}:${REMOTE_PORT}"
  if [ "$PROTOCOL" = udp ]; then
    # Plain udp-listen fails in socat 1.8 ("unknown address family 0");
    # the explicit IPv4 form works. VPN remotes are IPv4 in practice.
    socat "udp4-listen:${LOCAL_PORT},fork,reuseaddr" \
          "udp4:${REMOTE_HOST}:${REMOTE_PORT}" &
  else
    socat "tcp-listen:${LOCAL_PORT},fork,reuseaddr" \
          "tcp:${REMOTE_HOST}:${REMOTE_PORT}" &
  fi
  pids="$pids $!:$PROTOCOL:$LOCAL_PORT"
done

# A socat that died at startup (e.g. local port already in use) must
# not leave the container looking healthy with a dead forward.
if [ -n "$pids" ]; then
  sleep 1
  for entry in $pids; do
    if ! kill -0 "${entry%%:*}" 2>/dev/null; then
      die "socat failed to start the ${entry#*:} forward (see log above)"
    fi
  done
fi

# Force all args into openfortivpn
if [ "$1" = "openfortivpn" ]; then
  shift
fi

# Default to TUN mode unless the user set --tun themselves.
# Match whole arguments only, so e.g. a password containing
# " --tun" does not suppress it.
tun_set=
for arg in "$@"; do
  case "$arg" in
    --tun|--tun=*) tun_set=1 ;;
  esac
done
if [ -z "$tun_set" ]; then
  set -- "$@" --tun=1
fi

# Supervise both openfortivpn and the socat listeners: a listener that
# dies after the startup check above must not leave the container
# looking healthy with a dead forward. Exit (non-zero if a listener
# died) so the restart policy brings the whole thing back.
# A dead child can linger as a zombie, and kill -0 succeeds on a
# zombie, so check the /proc state too.
alive() {
  [ -d "/proc/$1" ] || return 1
  [ "$(cut -d' ' -f3 "/proc/$1/stat" 2>/dev/null)" != "Z" ]
}

kill_listeners() {
  for entry in $pids; do
    kill "${entry%%:*}" 2>/dev/null
  done
}

openfortivpn "$@" &
vpn_pid=$!
trap 'kill -TERM "$vpn_pid" 2>/dev/null' TERM INT

while alive "$vpn_pid"; do
  for entry in $pids; do
    if ! alive "${entry%%:*}"; then
      echo "docker-entrypoint: socat for the ${entry#*:} forward died; exiting" >&2
      kill -TERM "$vpn_pid" 2>/dev/null
      wait "$vpn_pid" 2>/dev/null
      kill_listeners
      exit 1
    fi
  done
  sleep 2
done

wait "$vpn_pid"
status=$?
kill_listeners
exit "$status"
