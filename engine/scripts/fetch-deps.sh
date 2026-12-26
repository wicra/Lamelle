#!/usr/bin/env bash
# Downloads the third-party sources the slicing engine needs, pinned to the versions
# (and SHA-256) that ElegooSlicer itself uses in deps/*.cmake.
# Usage: fetch-deps.sh <dir>
set -euo pipefail
OUT="${1:?usage: fetch-deps.sh <dir>}"; mkdir -p "$OUT/dl"
get() { # name url sha256
  local name="$1" url="$2" sha="$3" file="$OUT/dl/$(basename "$1")-$(basename "$2")"
  [ -d "$OUT/$name" ] && return 0
  [ -f "$file" ] || curl -fsSL --retry 4 --retry-delay 3 -o "$file" "$url"
  echo "$sha  $file" | sha256sum -c --quiet - || { rm -f "$file"; echo "bad checksum: $url" >&2; exit 1; }
  local tmp="$OUT/.x-$name"; rm -rf "$tmp"; mkdir -p "$tmp"
  case "$file" in *.zip) unzip -q "$file" -d "$tmp" ;; *) tar xf "$file" -C "$tmp" ;; esac
  mv "$tmp"/* "$OUT/$name"; rmdir "$tmp"
  echo "fetched $name"
}
get boost   https://github.com/boostorg/boost/releases/download/boost-1.84.0/boost-1.84.0.tar.gz 4d27e9efed0f6f152dc28db6430b9d3dfb40c0345da7342eaa5a987dde57bd95
get tbb     https://github.com/oneapi-src/oneTBB/archive/refs/tags/v2021.5.0.zip 83ea786c964a384dd72534f9854b419716f412f9d43c0be88d41874763e7bb47
get eigen   https://gitlab.com/libeigen/eigen/-/archive/5.0.1/eigen-5.0.1.zip 0dbb1f9e3aaad66f352c03227d8c983f6f0b49e0b07e71a7300f4abcc01aee12
get cgal    https://github.com/CGAL/cgal/releases/download/v5.6.3/CGAL-5.6.3.zip 5d577acb4a9918ccb960491482da7a3838f8d363aff47e14d703f19fd84733d4
get nlopt   https://github.com/stevengj/nlopt/archive/v2.5.0.tar.gz c6dd7a5701fff8ad5ebb45a3dc8e757e61d52658de3918e38bab233e7fd3b4ae
get cereal  https://github.com/USCiLab/cereal/archive/refs/tags/v1.3.0.zip 71642cb54658e98c8f07a0f0d08bf9766f1c3771496936f6014169d3726d9657
get libnoise https://github.com/SoftFever/Orca-deps-libnoise/archive/refs/tags/1.0.zip 96ffd6cc47898dd8147aab53d7d1b1911b507d9dbaecd5613ca2649468afd8b6
get zlib    https://github.com/madler/zlib/archive/refs/tags/v1.2.13.zip c2856951bbf30e30861ace3765595d86ba13f2cf01279d901f6c62258c57f4ff
get png     https://github.com/glennrp/libpng/archive/refs/tags/v1.6.35.zip 3d22d46c566b1761a0e15ea397589b3a5f36ac09b7c785382e6470156c04247f
get jpeg    https://github.com/libjpeg-turbo/libjpeg-turbo/archive/refs/tags/3.0.1.zip d6d99e693366bc03897677650e8b2dfa76b5d6c54e2c9e70c03f0af821b0a52f
get occt    https://github.com/Open-Cascade-SAS/OCCT/archive/refs/tags/V7_6_0.zip 28334f0e98f1b1629799783e9b4d21e05349d89e695809d7e6dfa45ea43e1dbc
get draco   https://github.com/google/draco/archive/refs/tags/1.5.7.zip 27b72ba2d5ff3d0a9814ad40d4cb88f8dc89a35491c0866d952473f8f9416b77
