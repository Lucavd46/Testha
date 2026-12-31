#!/usr/bin/env bash
# Installe à l'avance les outils natifs demandés par la compilation Android, avec de nouveaux essais.
# Gradle les télécharge sinon une seule fois : une archive abîmée fait échouer tout le job (vu le 30/12/2026).
# Versions : celles de Flutter 3.38.5 et de ses extensions. Une version oubliée reste téléchargée par Gradle.
set -euo pipefail
sdk=${ANDROID_HOME:-${ANDROID_SDK_ROOT:?}}
manager="$sdk/cmdline-tools/latest/bin/sdkmanager"
for package in 'ndk;28.2.13676358' 'ndk;27.0.12077973' 'cmake;3.22.1'; do
  dir="$sdk/${package/;//}"
  for attempt in 1 2 3 4; do
    [ -f "$dir/source.properties" ] && break
    # Reste d'un téléchargement interrompu : sdkmanager le croirait installé.
    rm -rf "$dir"
    # « yes » s'arrête quand sdkmanager a fini : son code ne compte pas, seul le fichier attendu fait foi.
    (yes || true) | "$manager" --sdk_root="$sdk" "$package" > /tmp/sdkmanager.log 2>&1 || true
    [ -f "$dir/source.properties" ] && break
    echo "Essai $attempt raté pour $package"; tail -c 600 /tmp/sdkmanager.log
    [ "$attempt" = 4 ] && exit 1
    sleep $((attempt * 10))
  done
  echo "$package prêt"
done
