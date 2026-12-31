#!/usr/bin/env bash
# Moteur PDF pour les tests sur cet ordinateur (Linux x64), à la version embarquée dans l'app Android.
# Usage : export PDFIUM_PATH=$(bash tool/pdfium_host.sh)
set -euo pipefail
dir="${PDFIUM_DIR:-${TMPDIR:-/tmp}/pdfium-7520}"
sum=e737634cca16ba28b760077b915b469bea076b71f208769c56fb96ee138e876f
if [ ! -f "$dir/lib/libpdfium.so" ]; then
  mkdir -p "$dir"
  curl -sSfL --retry 4 -o "$dir/pdfium.tgz" "https://github.com/bblanchon/pdfium-binaries/releases/download/chromium%2F7520/pdfium-linux-x64.tgz"
  echo "$sum  $dir/pdfium.tgz" | sha256sum -c - >&2
  tar xzf "$dir/pdfium.tgz" -C "$dir" lib/libpdfium.so
fi
echo "$dir/lib/libpdfium.so"
