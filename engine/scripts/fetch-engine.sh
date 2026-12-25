#!/usr/bin/env bash
# Gets the ElegooSlicer sources the engine is made from, at the pinned commit (version 1.5.3.5).
# Usage: fetch-engine.sh <dir>
set -euo pipefail
OUT="${1:?usage: fetch-engine.sh <dir>}"
COMMIT=2d507e39a96ab9562b35d06b23ef5df8fe613297

[ "$(git -C "$OUT" rev-parse HEAD 2>/dev/null || true)" = "$COMMIT" ] && exit 0
mkdir -p "$OUT"
git -C "$OUT" init -q
# Only the needed folders: the whole repository is several hundred megabytes.
git -C "$OUT" config core.sparseCheckout true
git -C "$OUT" sparse-checkout set --no-cone '/*' '!/doc' '!/SoftFever_doc' '!/tests' '!/sandboxes' '!/resources/*' \
    '/resources/profiles/Elegoo*' '/resources/profiles/OrcaFilamentLibrary*' '/resources/info' '/resources/flush' '/resources/calib' '/resources/handy_models' \
    '/resources/fonts/Sarabun-SemiBold.ttf' '/resources/fonts/OFL.txt' '!/resources/web' '!/resources/images'
git -C "$OUT" fetch -q --depth 1 https://github.com/ELEGOO-3D/elegooslicer "$COMMIT"
git -C "$OUT" checkout -q FETCH_HEAD
