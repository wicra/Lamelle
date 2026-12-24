#!/usr/bin/env bash
# Installs ElegooSlicer (headless use) into $SLICER_HOME (default /opt/slicer) on Debian/Ubuntu x86_64.
# Usage: sudo SLICER_VERSION=1.5.3.5 scripts/install-slicer.sh
set -euo pipefail

VERSION="${SLICER_VERSION:-1.5.3.5}"
DEST="${SLICER_HOME:-/opt/slicer}"
URL="https://github.com/ELEGOO-3D/ElegooSlicer/releases/download/v${VERSION}/ElegooSlicer_Linux_V${VERSION}.AppImage"

if [ "$(uname -m)" != "x86_64" ]; then
  echo "ElegooSlicer ships a Linux AppImage for x86_64 only. See docs/DEPLOYMENT.md (ARM)." >&2
  exit 1
fi

if [ "${SKIP_APT:-0}" != "1" ]; then
  apt-get update
  apt-get install -y --no-install-recommends curl ca-certificates xvfb xauth \
    libglu1-mesa libopengl0 libmspack0 libgtk-3-0 libwebkit2gtk-4.1-0
fi

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
curl -fsSL -o "$tmp/slicer.AppImage" "$URL"
chmod +x "$tmp/slicer.AppImage"
(cd "$tmp" && ./slicer.AppImage --appimage-extract >/dev/null)
rm -rf "$DEST"; mkdir -p "$(dirname "$DEST")"
mv "$tmp/squashfs-root" "$DEST"
echo "Installed ElegooSlicer ${VERSION} to ${DEST}"
echo "Smoke test: SLICER_HOME=${DEST} npx vitest run test/e2e-real-slicer.test.ts"
