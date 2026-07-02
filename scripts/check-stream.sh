#!/usr/bin/env bash
# rtsp-relay-check: verify that a camera's stream is working.
#
#   rtsp-relay-check <camera-name>            # probe the relay's RTSP output
#   rtsp-relay-check <camera-name> --source   # probe the camera's raw RTP feed
#
# Probing the source tells you whether the camera's multicast is reaching this
# server at all; probing the output tells you what the Android app will see.
set -euo pipefail

CONF_DIR="${RTSP_RELAY_CONF_DIR:-/etc/rtsp-relay}"
GEN=/usr/local/lib/rtsp-relay/generate_config.py

name="${1:-}"
if [[ -z "$name" ]]; then
    echo "usage: rtsp-relay-check <camera-name> [--source]" >&2
    echo >&2
    echo "cameras defined in $CONF_DIR/cameras.yml:" >&2
    python3 "$GEN" -i "$CONF_DIR/cameras.yml" --list 2>/dev/null \
        | cut -f1 | sed 's/^/    /' >&2 || true
    exit 2
fi

line="$(python3 "$GEN" -i "$CONF_DIR/cameras.yml" --list --host 127.0.0.1 \
        | awk -F'\t' -v n="$name" '$1 == n')"
if [[ -z "$line" ]]; then
    echo "error: no camera named '$name' in $CONF_DIR/cameras.yml" >&2
    exit 1
fi
src="$(cut -f2 <<<"$line")"
url="$(cut -f3 <<<"$line")"

probe=(ffprobe -v error
       -select_streams v:0
       -show_entries stream=codec_name,width,height,avg_frame_rate
       -of default=noprint_wrappers=1)

if [[ "${2:-}" == "--source" ]]; then
    echo "Probing camera source: $src (up to 20 s)..."
    if [[ "$src" == *.sdp ]]; then
        timeout 20 "${probe[@]}" -protocol_whitelist file,udp,rtp -i "$src"
    else
        timeout 20 "${probe[@]}" -i "$src"
    fi
    echo "OK: camera source is reaching this server."
else
    echo "Probing relay output: $url (up to 20 s)..."
    timeout 20 "${probe[@]}" -rtsp_transport tcp -i "$url"
    echo "OK: this is what viewers connecting to this server get."
fi
