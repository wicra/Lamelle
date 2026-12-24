#!/usr/bin/env bash
# Builds the engine's third-party libraries as static archives.
# Usage: build-deps.sh <sources-dir> <build-dir> <install-prefix> [extra cmake args, e.g. an NDK toolchain]
set -euo pipefail
SRC="$(realpath "$1")"; mkdir -p "$2" "$3"; BLD="$(realpath "$2")"; PFX="$(realpath "$3")"; shift 3
JOBS="${JOBS:-$(nproc)}"

build() { # name [cmake args…]
  local name="$1"; shift
  [ -f "$PFX/.done-$name" ] && return 0
  echo "== $name"
  cmake -S "$SRC/$name" -B "$BLD/$name" -G Ninja \
    -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$PFX" \
    -DCMAKE_PREFIX_PATH="$PFX" -DCMAKE_FIND_ROOT_PATH="$PFX" \
    -DBUILD_SHARED_LIBS=OFF -DCMAKE_POSITION_INDEPENDENT_CODE=ON \
    -DCMAKE_POLICY_VERSION_MINIMUM=3.5 -DCMAKE_INSTALL_LIBDIR=lib \
    "${COMMON[@]}" "$@" >"$BLD/$name.log" 2>&1 || { tail -40 "$BLD/$name.log"; exit 1; }
  cmake --build "$BLD/$name" -j"$JOBS" --target install >>"$BLD/$name.log" 2>&1 || { grep -m20 -E 'error|FAILED' "$BLD/$name.log"; tail -20 "$BLD/$name.log"; exit 1; }
  touch "$PFX/.done-$name"
}
COMMON=("$@")

# lld refuses the version script of zlib's shared flavour, which is built even though it is not used.
case "$*" in *android*) build zlib -DCMAKE_SHARED_LINKER_FLAGS=-Wl,--undefined-version ;; *) build zlib ;; esac
# zlib always builds its shared flavour too; keep only the static one.
rm -f "$PFX"/lib/libz.so* 
build png -DPNG_SHARED=OFF -DPNG_STATIC=ON -DPNG_TESTS=OFF -DPNG_ARM_NEON=off -DZLIB_ROOT="$PFX"
build jpeg -DENABLE_SHARED=OFF -DENABLE_STATIC=ON -DWITH_TURBOJPEG=OFF -DWITH_SIMD=OFF -DCMAKE_INSTALL_LIBDIR="$PFX/lib"
build eigen -DBUILD_TESTING=OFF -DEIGEN_BUILD_DOC=OFF -DEIGEN_BUILD_BLAS=OFF -DEIGEN_BUILD_LAPACK=OFF -DEIGEN_BUILD_TESTING=OFF
build cereal -DJUST_INSTALL_CEREAL=ON
build nlopt -DNLOPT_PYTHON=OFF -DNLOPT_OCTAVE=OFF -DNLOPT_MATLAB=OFF -DNLOPT_GUILE=OFF -DNLOPT_SWIG=OFF -DNLOPT_TESTS=OFF
build libnoise
# TBB cuts "-Werror" out of the NDK's "-Werror=format-security": do not let the NDK add it.
build tbb -DTBB_TEST=OFF -DTBB_STRICT=OFF -DANDROID_DISABLE_FORMAT_STRING_CHECKS=ON
build boost '-DBOOST_EXCLUDE_LIBRARIES=contract;fiber;numpy;python;mpi;graph_parallel;stacktrace;wave;test;cobalt;json;url;type_erasure' \
  -DBOOST_LOCALE_ENABLE_ICU=OFF -DBUILD_TESTING=OFF -DBOOST_IOSTREAMS_ENABLE_BZIP2=OFF -DBOOST_IOSTREAMS_ENABLE_ZSTD=OFF -DBOOST_IOSTREAMS_ENABLE_LZMA=OFF
# CGAL is header-only; GMP/MPFR are not needed because Boost.Multiprecision takes over.
if [ ! -f "$PFX/.done-cgal" ]; then cp -r "$SRC/cgal/include/CGAL" "$PFX/include/"; touch "$PFX/.done-cgal"; fi
echo "deps ready in $PFX"
