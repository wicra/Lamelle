#!/usr/bin/env bash
# Gathers the files the engine reads at run time: Elegoo profiles, the shared filament library, purge data, a font,
# calibration objects and translations (needs gettext, zip and pip). The rest of ElegooSlicer's resources (other vendors, icons, web pages) is left out.
#   scripts/pack-resources.sh <elegooslicer sources> <output folder> [languages...]
set -euo pipefail
elegoo="$1"
src="$elegoo/resources"
out="$2"
shift 2
languages=("$@")
[ ${#languages[@]} -gt 0 ] || languages=(fr de es it nl pt_BR pl)

rm -rf "$out"
mkdir -p "$out/profiles" "$out/i18n"
for vendor in Elegoo OrcaFilamentLibrary; do
    cp "$src/profiles/$vendor.json" "$out/profiles/"
    cp -r "$src/profiles/$vendor" "$out/profiles/"
done
cp -r "$src/info" "$src/flush" "$out/"
mkdir "$out/fonts" # for text on objects
cp "$src/fonts/Sarabun-SemiBold.ttf" "$out/fonts/text.ttf"
cp "$src/fonts/OFL.txt" "$(dirname "$0")"/../fonts/* "$out/fonts/"
for language in "${languages[@]}"; do
    mkdir -p "$out/i18n/$language"
    ours="$(dirname "$0")/../i18n/$language.po" # what theirs does not have
    [ -e "$ours" ] || ours=/dev/null
    msgcat --use-first "$ours" "$elegoo/localization/i18n/$language/"ElegooSlicer*.po | msgfmt -o "$out/i18n/$language/ElegooSlicer.mo" -
done
python3 -I "$(dirname "$0")/extract-ui.py" "$elegoo" "$out/layout.json"
libs="$(mktemp -d)"
trap 'rm -rf "$libs"' EXIT
python3 -m pip install --quiet --disable-pip-version-check --only-binary :all: --target "$libs" DracoPy==2.2.0 numpy
python3 -I "$(dirname "$0")/pack-calibration.py" "$elegoo" "$out/calibration" "$libs"
cp "$(dirname "$0")"/../models/*.3mf "$out/models/" # ours
cp "$elegoo/LICENSE.txt" "$out/LICENSE-ElegooSlicer.txt"
# JSON files are read once at start: smaller is faster on a phone.
python3 -I - "$out/profiles" <<'PY'
import json, pathlib, sys
for path in pathlib.Path(sys.argv[1]).rglob("*.json"):
    path.write_text(json.dumps(json.loads(path.read_text(encoding="utf-8")), ensure_ascii=False, separators=(",", ":")), encoding="utf-8")
PY
# The app ships one archive and unpacks it at its first start.
(cd "$out" && rm -f ../resources.zip && find . -type f | LC_ALL=C sort | TZ=UTC zip -q -X -@ ../resources.zip)
du -sh "$out" "$(dirname "$out")/resources.zip"
