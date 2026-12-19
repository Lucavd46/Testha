#!/usr/bin/env bash
# Parcours E2E sur émulateur Android (lancé par la CI dans android-emulator-runner).
# Prérequis : API UNLIMITED joignable sur l'hôte au port 3000 (10.0.2.2 depuis l'émulateur).
set -euo pipefail
cd "$(dirname "$0")/.."
OUT=build/e2e
mkdir -p "$OUT/frames" "$OUT/steps"
adb wait-for-device
adb shell settings put global window_animation_scale 0 || true
adb shell settings put global transition_animation_scale 0 || true
adb shell settings put global animator_duration_scale 0 || true
# Émulateur lent en CI : le lanceur (en arrière-plan) déclenche parfois une boîte « Pixel Launcher isn't responding »
# qui recouvre l'app et intercepte les touchers (vu sur la capture 03d). On masque ces dialogues système.
adb shell settings put global hide_error_dialogs 1 || true
adb shell settings put secure anr_show_background 0 || true
adb shell am broadcast -a android.intent.action.CLOSE_SYSTEM_DIALOGS >/dev/null 2>&1 || true
adb logcat -c
adb shell run-as app.unlimited.unlimited rm -f cache/e2e_step 2>/dev/null || true

# Captures côté hôte toutes les 2 s, nommées d'après la dernière étape annoncée par le test.
(
  while true; do
    s=$(adb shell run-as app.unlimited.unlimited cat cache/e2e_step 2>/dev/null | tr -cd 'a-z0-9-' || true)
    [ "$s" = "fin" ] && break
    if [ -n "$s" ]; then
      f="$OUT/frames/${s}-$(date +%s).png"
      adb exec-out screencap -p > "$f" 2>/dev/null || rm -f "$f"
    fi
    sleep 2
  done
) &
SHOTS=$!

status=0
flutter test integration_test/app_test.dart -d emulator-5554 \
  --dart-define=API_URL=http://10.0.2.2:3000 2>&1 | tee "$OUT/flutter-test.log" || status=$?
sleep 3
kill "$SHOTS" 2>/dev/null || true
adb logcat -d > "$OUT/logcat.txt" || true

# Dernière capture de chaque étape (l'écran le plus « chargé »).
for step in $(ls "$OUT/frames" | sed -E 's/-[0-9]+\.png$//' | sort -u | grep -v '^transition$'); do
  last=$(ls "$OUT/frames/$step-"*.png | sort | tail -1)
  cp "$last" "$OUT/steps/$step.png"
done
ls -la "$OUT/steps"
# Copie des captures dans le journal (base64) : lisibles même là où les artefacts ne sont pas téléchargeables.
for f in "$OUT/steps/"*.png; do
  [ -f "$f" ] && echo "E2E_IMG $(basename "$f") $(base64 -w0 "$f")"
done
exit "$status"
