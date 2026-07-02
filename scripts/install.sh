#!/usr/bin/env bash
# Install (or upgrade) the RTSP relay on an Ubuntu server.
#
#   sudo ./scripts/install.sh
#
# Works online (downloads MediaMTX) or offline (uses the tarball shipped in
# vendor/ by scripts/make-offline-bundle.sh). Safe to re-run: upgrades the
# binary and scripts but never overwrites an existing /etc/rtsp-relay/cameras.yml.
set -euo pipefail

MEDIAMTX_VERSION="${MEDIAMTX_VERSION:-v1.19.2}"

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONF_DIR=/etc/rtsp-relay
BIN_DIR=/usr/local/bin
LIB_DIR=/usr/local/lib/rtsp-relay
SERVICE=rtsp-relay

if [[ $EUID -ne 0 ]]; then
    echo "error: must run as root:  sudo $0" >&2
    exit 1
fi

case "$(uname -m)" in
    x86_64)  ARCH=amd64 ;;
    aarch64) ARCH=arm64 ;;
    *) echo "error: unsupported architecture: $(uname -m)" >&2; exit 1 ;;
esac

# --- MediaMTX binary ---------------------------------------------------------
TARBALL="$REPO_DIR/vendor/mediamtx_${MEDIAMTX_VERSION}_linux_${ARCH}.tar.gz"
if [[ ! -f "$TARBALL" ]]; then
    URL="https://github.com/bluenviron/mediamtx/releases/download/${MEDIAMTX_VERSION}/mediamtx_${MEDIAMTX_VERSION}_linux_${ARCH}.tar.gz"
    echo "MediaMTX tarball not found in vendor/ - downloading ${MEDIAMTX_VERSION} (${ARCH})..."
    mkdir -p "$REPO_DIR/vendor"
    if ! curl -fL --retry 3 -o "$TARBALL" "$URL"; then
        rm -f "$TARBALL"
        echo "error: download failed and no offline tarball is present." >&2
        echo "On an internet-connected machine, run scripts/make-offline-bundle.sh" >&2
        echo "and copy the resulting bundle to this server." >&2
        exit 1
    fi
fi

# --- Dependencies (ffmpeg does the stream ingest; PyYAML parses cameras.yml) --
missing=()
command -v ffmpeg  >/dev/null || missing+=(ffmpeg)
command -v python3 >/dev/null || missing+=(python3)
python3 -c 'import yaml' 2>/dev/null || missing+=(python3-yaml)
if ((${#missing[@]})); then
    echo "Installing missing packages: ${missing[*]}"
    if ! { apt-get update -qq && apt-get install -y -qq "${missing[@]}"; }; then
        echo "error: could not install ${missing[*]} (offline system?)." >&2
        echo "These must be installed during lab staging while internet is available:" >&2
        echo "    sudo apt-get install ${missing[*]}" >&2
        exit 1
    fi
fi

# --- Install binary, scripts, config -----------------------------------------
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
tar -xzf "$TARBALL" -C "$tmp" mediamtx
install -m 755 "$tmp/mediamtx" "$BIN_DIR/mediamtx"
echo "Installed MediaMTX ${MEDIAMTX_VERSION} -> $BIN_DIR/mediamtx"

id -u rtsp-relay >/dev/null 2>&1 || \
    useradd --system --no-create-home --shell /usr/sbin/nologin rtsp-relay

install -d -m 755 "$CONF_DIR" "$CONF_DIR/sdp" "$LIB_DIR"
if [[ ! -f "$CONF_DIR/cameras.yml" ]]; then
    install -m 644 "$REPO_DIR/cameras.yml" "$CONF_DIR/cameras.yml"
    echo "Installed starter camera list -> $CONF_DIR/cameras.yml (EDIT THIS)"
else
    echo "Keeping existing $CONF_DIR/cameras.yml"
fi
[[ -f "$CONF_DIR/sdp/example.sdp" ]] || \
    install -m 644 "$REPO_DIR/sdp/example.sdp" "$CONF_DIR/sdp/example.sdp"

install -m 755 "$REPO_DIR/scripts/generate_config.py" "$LIB_DIR/generate_config.py"
install -m 755 "$REPO_DIR/scripts/apply-config.sh"    "$BIN_DIR/rtsp-relay-apply"
install -m 755 "$REPO_DIR/scripts/check-stream.sh"    "$BIN_DIR/rtsp-relay-check"
install -m 755 "$REPO_DIR/scripts/relay-health.sh"    "$BIN_DIR/rtsp-relay-health"

python3 "$LIB_DIR/generate_config.py" \
    -i "$CONF_DIR/cameras.yml" -o "$CONF_DIR/mediamtx.yml"

install -m 644 "$REPO_DIR/systemd/rtsp-relay.service" "/etc/systemd/system/${SERVICE}.service"
systemctl daemon-reload
systemctl enable --now "$SERVICE"

sleep 1
if systemctl is-active --quiet "$SERVICE"; then
    echo
    echo "== $SERVICE is running =="
    echo "Streams served by this server:"
    python3 "$LIB_DIR/generate_config.py" -i "$CONF_DIR/cameras.yml" \
        --list --host "$(hostname -I | awk '{print $1}')" | awk -F'\t' '{printf "    %-20s %s\n", $1, $3}'
    echo
    echo "Next steps:"
    echo "  * edit $CONF_DIR/cameras.yml, then run: sudo rtsp-relay-apply"
    echo "  * verify a stream:                      rtsp-relay-check <camera-name>"
    echo "  * failover between two servers:         see docs/FAILOVER.md"
else
    echo "error: $SERVICE failed to start. Logs:" >&2
    journalctl -u "$SERVICE" --no-pager -n 20 >&2
    exit 1
fi
