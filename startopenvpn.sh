#!/bin/bash
#
# startopenvpn.sh — connect to an OpenVPN server that uses static-challenge
# 2FA, fetching the TOTP code from 1Password automatically.
#
# The server's profile uses `static-challenge` (scrv1 format): the OpenVPN
# client normally prompts for the OTP and sends
#   SCRV1:base64(password):base64(otp)
# as the password. This script builds that string itself so no interactive
# prompt is needed.
#
# Usage:
#   startopenvpn.sh          connect once, exit when the tunnel closes
#   startopenvpn.sh --loop   reconnect automatically each time the tunnel
#                            closes (e.g. a server-enforced 24h cycle)
#
set -euo pipefail

# ---- Configuration — edit the defaults or override via environment ----
OP_BIN="${OP_BIN:-$(command -v op || echo /opt/homebrew/bin/op)}"
OPENVPN_BIN="${OPENVPN_BIN:-$(command -v openvpn2 || command -v openvpn || echo /opt/homebrew/sbin/openvpn)}"
VPN_PROFILE="${VPN_PROFILE:-$HOME/.config/profile-userlocked.ovpn}"
VPN_AUTHFILE="${VPN_AUTHFILE:-$HOME/.openvpnauth.txt}"   # line 1: username, line 2: password
OP_ITEM="${OP_ITEM:-lsstovpn}"                           # 1Password item holding the TOTP
# -----------------------------------------------------------------------

LOOP=0
case "${1:-}" in
    --loop) LOOP=1 ;;
    "") ;;
    *) echo "usage: $(basename "$0") [--loop]" >&2; exit 2 ;;
esac

for f in "$OP_BIN" "$OPENVPN_BIN"; do
    [[ -x "$f" ]] || { echo "error: required binary not found: $f" >&2; exit 1; }
done
[[ -r "$VPN_PROFILE" ]]  || { echo "error: VPN profile not found: $VPN_PROFILE" >&2; exit 1; }
[[ -r "$VPN_AUTHFILE" ]] || { echo "error: auth file not found: $VPN_AUTHFILE" >&2; exit 1; }

log() { echo "$(date '+%F %T') startopenvpn: $*" >&2; }

umask 077
WORKDIR="$(mktemp -d)"
OVPN_PID=""
TUNNEL_START=0

# openvpn runs in the background and we `wait` on it, so a SIGTERM (e.g.
# from `launchctl bootout`) is handled right away instead of after openvpn
# exits. sudo relays the TERM to openvpn, which tears down routes cleanly.
cleanup() {
    if [[ -n "$OVPN_PID" ]]; then
        kill -TERM "$OVPN_PID" 2>/dev/null || true
        wait "$OVPN_PID" 2>/dev/null || true
    fi
    rm -rf "$WORKDIR"
}
trap cleanup EXIT
trap 'exit 130' INT TERM

# Profile copy without the static-challenge directive, so openvpn doesn't
# stop to prompt for the OTP.
grep -v '^static-challenge' "$VPN_PROFILE" > "$WORKDIR/profile.ovpn"

connect() {
    local otp username password rc
    TUNNEL_START=0
    # Explicit check: when connect runs as `connect || true`, set -e is
    # suspended, and a failed/denied 1Password call would otherwise send an
    # empty OTP to the server.
    if ! otp="$("$OP_BIN" item get --otp "$OP_ITEM")" || [[ -z "$otp" ]]; then
        log "could not get OTP from 1Password (locked, or approval denied/timed out)"
        return 1
    fi
    username="$(sed -n 1p "$VPN_AUTHFILE")"
    password="$(sed -n 2p "$VPN_AUTHFILE")"

    printf '%s\nSCRV1:%s:%s\n' \
        "$username" \
        "$(printf %s "$password" | base64)" \
        "$(printf %s "$otp" | base64)" > "$WORKDIR/auth"

    # Time the tunnel from here, not from the 1Password call, so a slow
    # Touch ID approval isn't mistaken for a healthy connection.
    TUNNEL_START=$(date +%s)
    sudo "$OPENVPN_BIN" --client --config "$WORKDIR/profile.ovpn" \
        --auth-user-pass "$WORKDIR/auth" &
    OVPN_PID=$!
    rc=0
    wait "$OVPN_PID" || rc=$?
    OVPN_PID=""
    return "$rc"
}

if (( ! LOOP )); then
    connect
    exit
fi

# Loop mode: reconnect whenever the tunnel closes. An exit within 60s counts
# as a failure (bad auth, unreachable server); three in a row aborts rather
# than hammering the server.
#
# Under launchd (see local.startopenvpn.plist) KeepAlive restarts the script
# after it gives up, but no sooner than ThrottleInterval seconds after the
# last start, which serves as the long backoff.
failures=0
while true; do
    connect || true
    if (( TUNNEL_START == 0 )); then
        elapsed=0                       # never got as far as openvpn
    else
        elapsed=$(( $(date +%s) - TUNNEL_START ))
    fi
    if (( elapsed < 60 )); then
        failures=$(( failures + 1 ))
        if (( failures >= 3 )); then
            log "error: 3 consecutive rapid exits — check credentials/server, giving up"
            exit 1
        fi
        log "tunnel closed after ${elapsed}s (failure $failures/3), retrying in 10s..."
        sleep 10
    else
        failures=0
        log "tunnel closed after $(( elapsed / 3600 ))h$(( (elapsed % 3600) / 60 ))m, reconnecting..."
    fi
done
