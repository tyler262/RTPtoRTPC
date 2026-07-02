#!/usr/bin/env bash
# Build a self-contained bundle for installing/upgrading on servers WITHOUT
# internet access. Run this on any internet-connected machine:
#
#   ./scripts/make-offline-bundle.sh
#
# then copy dist/rtsp-relay-offline-*.tar.gz to the target server:
#
#   tar -xzf rtsp-relay-offline-*.tar.gz
#   cd rtsp-relay && sudo ./scripts/install.sh
#
# Note: ffmpeg, python3 and python3-yaml are NOT in the bundle - they are
# installed from apt during lab staging (install.sh does this automatically
# when internet is available) and survive field upgrades unchanged.
set -euo pipefail

MEDIAMTX_VERSION="${MEDIAMTX_VERSION:-v1.19.2}"
ARCHES="${ARCHES:-amd64}"   # add arm64 if any server needs it: ARCHES="amd64 arm64"

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
mkdir -p "$REPO_DIR/vendor" "$REPO_DIR/dist"

for arch in $ARCHES; do
    f="$REPO_DIR/vendor/mediamtx_${MEDIAMTX_VERSION}_linux_${arch}.tar.gz"
    if [[ -f "$f" ]]; then
        echo "Already have $(basename "$f")"
    else
        url="https://github.com/bluenviron/mediamtx/releases/download/${MEDIAMTX_VERSION}/mediamtx_${MEDIAMTX_VERSION}_linux_${arch}.tar.gz"
        echo "Downloading $(basename "$f")..."
        curl -fL --retry 3 -o "$f" "$url"
    fi
done

stamp="$(date +%Y%m%d)"
out="$REPO_DIR/dist/rtsp-relay-offline-${MEDIAMTX_VERSION}-${stamp}.tar.gz"
tar -czf "$out" \
    --exclude '.git' \
    --exclude 'dist' \
    --transform 's,^\.,rtsp-relay,' \
    -C "$REPO_DIR" .

echo
echo "Offline bundle ready: $out"
echo "Copy it to the target server, extract, and run: sudo rtsp-relay/scripts/install.sh"
