#!/usr/bin/env bash
# APK ARM64 de la bêta privée, relié au serveur déployé (HTTPS obligatoire, adresse non modifiable).
# Usage : tool/build_beta_apk.sh https://api.exemple.fr
# Signature : android/key.properties si présent (clé de bêta stable), sinon clé de debug.
set -euo pipefail
url="${1:?URL HTTPS de l’API requise}"
url="${url%/}"
case "$url" in https://*) ;; *) echo "HTTPS obligatoire" >&2; exit 1;; esac
host="${url#https://}"; host="${host%%/*}"
cd "$(dirname "$0")/.."
flutter build apk --release --split-per-abi --target-platform android-arm64 \
  --dart-define=APP_ENV=prod \
  --dart-define=API_URL="$url" \
  --dart-define=APPROVED_HOSTS="$host"
ls -la build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
