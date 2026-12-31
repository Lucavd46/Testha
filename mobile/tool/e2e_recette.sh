#!/usr/bin/env bash
# Recette F15 sur un émulateur : une soirée complète, puis coupure réseau, arrêt forcé, relance, texte à 200 %, second compte.
# L'application de test est lancée sans l'outil flutter, pour survivre à l'arrêt forcé ; elle demande au script
# ce qu'une personne ferait sur le téléphone (étapes « cmd-… »). API réelle sur le port 3000 de l'hôte.
# Usage : e2e_recette.sh [recette|recits]   (« recits » : les trois récits de F30, même écran avant et après l'arrêt forcé)
set -euo pipefail
# Quoi qu'il arrive, arrêter ce qui tourne en arrière-plan : sinon le job GitHub attend sa limite de 45 minutes.
trap 'kill $(jobs -p) 2>/dev/null || true' EXIT
cd "$(dirname "$0")/.."
OUT=build/e2e
SUITE=${1:-recette}
TARGET=recette_test.dart; [ "$SUITE" = recits ] && TARGET=stories_test.dart
mkdir -p "$OUT/frames" "$OUT/steps"
PKG=app.unlimited.unlimited
TAG=$(date +%s)

flutter build apk --debug --target-platform android-x64 --target integration_test/$TARGET --dart-define=SEUIL_ARCHIVE=true --dart-define=API_URL=http://10.0.2.2:3000
for s in window_animation_scale transition_animation_scale animator_duration_scale; do adb shell settings put global $s 0; done
adb shell settings put global hide_error_dialogs 1 || true
adb shell settings put secure anr_show_background 0 || true
adb shell pm disable-user --user 0 com.google.android.apps.nexuslauncher || true
adb install -r build/app/outputs/flutter-apk/app-debug.apk
echo "== Android $(adb shell getprop ro.build.version.release), $(adb shell wm size | tr -d '\r'), $(adb shell wm density | tr -d '\r')"
adb logcat -c || true
(adb logcat -v brief '*:E' > "$OUT/logcat-live.txt" 2>/dev/null || true) & LOG=$!

priv() { adb shell run-as $PKG cat "cache/$1" 2>/dev/null | tr -d '\r' || true; }
begin() { # phase
  adb shell "run-as $PKG sh -c 'mkdir -p cache; rm -f cache/e2e_step cache/e2e_result; echo $1:$TAG > cache/phase'"
  adb shell am start -n $PKG/.MainActivity
}
follow() { # phase
  local last= s f end=$((SECONDS + 900))
  while [ $SECONDS -lt $end ]; do
    s=$(priv e2e_step | tr -cd 'a-z0-9-')
    if [ "$s" != "$last" ]; then
      [ "$s" = transition ] || echo "[$1] $(date +%T) $s"
      case "$s" in
        cmd-retour) adb shell input keyevent KEYCODE_BACK ;;
        cmd-avion) adb shell cmd connectivity airplane-mode enable ;;
        cmd-reseau) adb shell cmd connectivity airplane-mode disable ;;
        cmd-texte-200) adb shell settings put system font_scale 2.0 ;;
        cmd-texte-100) adb shell settings put system font_scale 1.0 ;;
        cmd-notifications)
          adb shell pm clear-permission-flags $PKG android.permission.POST_NOTIFICATIONS user-fixed || true
          adb shell pm grant $PKG android.permission.POST_NOTIFICATIONS ;;
      esac
    fi
    last=$s
    case "$s" in
      fin) break ;;
      ''|cmd-*|transition) ;;
      *) f="$OUT/frames/${s}-$(date +%s).png"; adb exec-out screencap -p > "$f" 2>/dev/null || rm -f "$f" ;;
    esac
    sleep 2
  done
  priv e2e_result > "$OUT/result-recette-$1.txt"
}

# 1. Pixel 7. Pour la recette : thème sombre, notifications refusées une fois pour toutes par la personne.
if [ "$SUITE" = recette ]; then
  adb shell cmd uimode night yes
  adb shell pm revoke $PKG android.permission.POST_NOTIFICATIONS || true
  adb shell pm set-permission-flags $PKG android.permission.POST_NOTIFICATIONS user-fixed || true
fi
# Changer de thème fait recréer l'écran en cours par Android : on attend que ce soit fini avant de lancer l'application.
sleep 10
begin 1
follow 1
if [ "$(cat "$OUT/result-recette-1.txt")" = ok ]; then
  # 2. Arrêt forcé, toujours sans réseau ; pour la recette, écran de 360 × 640 dp, thème clair.
  adb shell am force-stop $PKG
  if [ "$SUITE" = recette ]; then
    adb shell cmd uimode night no
    adb shell wm size 720x1280
    adb shell wm density 320
  fi
  sleep 10
  begin 2
  follow 2
else
  echo "seconde partie non jouée" > "$OUT/result-recette-2.txt"
fi
adb shell cmd connectivity airplane-mode disable || true
kill $LOG 2>/dev/null || true

for step in $(ls "$OUT/frames" | sed -E 's/-[0-9]+\.png$//' | sort -u); do cp "$(ls "$OUT/frames/$step-"*.png | sort | tail -1)" "$OUT/steps/$step.png"; done
for f in "$OUT/steps/"*.png; do [ -f "$f" ] && echo "E2E_IMG $(basename "$f") $(base64 -w0 "$f")"; done
ok=0
for n in 1 2; do
  echo "== résultat, partie $n"; cat "$OUT/result-recette-$n.txt"; echo
  [ "$(cat "$OUT/result-recette-$n.txt")" = ok ] || ok=1
done
if [ $ok != 0 ]; then
  echo "== Dernières requêtes de l'API =="
  grep -ao '"method":"[A-Z]*","url":"[^"?]*\|"statusCode":[0-9]*' ../api.log 2>/dev/null | tail -40 || true
  grep -E "flutter|FATAL|AndroidRuntime" "$OUT/logcat-live.txt" | tail -40 || true
fi
exit $ok
