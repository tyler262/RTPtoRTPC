#!/usr/bin/env bash
# rtsp-relay-apply: regenerate the MediaMTX config from /etc/rtsp-relay/cameras.yml
# and apply it to the running service.
#
#   sudo rtsp-relay-apply             # hot-apply (unchanged streams keep playing)
#   sudo rtsp-relay-apply --restart   # force a full service restart
#
# If cameras.yml has a mistake, the error is printed and the running
# service keeps its previous (working) configuration.
set -euo pipefail

CONF_DIR="${RTSP_RELAY_CONF_DIR:-/etc/rtsp-relay}"
GEN=/usr/local/lib/rtsp-relay/generate_config.py
SERVICE=rtsp-relay

if [[ $EUID -ne 0 ]]; then
    echo "error: must run as root:  sudo rtsp-relay-apply" >&2
    exit 1
fi

tmp="$(mktemp)"
trap 'rm -f "$tmp"' EXIT
python3 "$GEN" -i "$CONF_DIR/cameras.yml" -o "$tmp"

# Overwrite in place (same inode) so MediaMTX's config file watcher notices
# the change and hot-reloads only the paths that changed.
cat "$tmp" > "$CONF_DIR/mediamtx.yml"

if [[ "${1:-}" == "--restart" ]]; then
    systemctl restart "$SERVICE"
    echo "Config applied; $SERVICE restarted."
elif systemctl is-active --quiet "$SERVICE"; then
    echo "Config applied; $SERVICE picks up changes automatically."
else
    echo "Config generated, but $SERVICE is not running."
    echo "Start it with:  sudo systemctl start $SERVICE"
fi

echo
echo "Streams served by this server:"
python3 "$GEN" -i "$CONF_DIR/cameras.yml" \
    --list --host "$(hostname -I | awk '{print $1}')" \
    | awk -F'\t' '{printf "    %-20s %s\n", $1, $3}'
