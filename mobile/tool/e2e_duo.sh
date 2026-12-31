#!/usr/bin/env bash
# Deux émulateurs Android en même temps, deux comptes indépendants, une seule API (port 3000 de l'hôte).
# Le premier émulateur (emulator-5554) est démarré par la CI ; ce script crée et démarre le second (emulator-5556).
# L'application de test est compilée une fois, installée sur les deux, puis lancée sans l'outil flutter :
# le rôle est déposé dans le dossier privé de l'application, qui y écrit ses étapes et son résultat.
set -euo pipefail
# Quoi qu'il arrive, arrêter ce qui tourne en arrière-plan : sinon le job GitHub attend sa limite de 45 minutes.
trap 'kill $(jobs -p) 2>/dev/null || true' EXIT
cd "$(dirname "$0")/.."
OUT=build/e2e
mkdir -p "$OUT/frames" "$OUT/steps"
PKG=app.unlimited.unlimited
A=emulator-5554
B=emulator-5556

flutter build apk --debug --target-platform android-x64 --target integration_test/duo_test.dart --dart-define=SEUIL_ARCHIVE=true --dart-define=API_URL=http://10.0.2.2:3000

SDK=${ANDROID_HOME:-$ANDROID_SDK_ROOT}
PATH="$SDK/cmdline-tools/latest/bin:$SDK/emulator:$SDK/platform-tools:$PATH"
echo no | avdmanager create avd --force -n duo2 -k 'system-images;android-34;google_apis;x86_64' -d pixel_7
printf 'hw.ramSize=3072\nhw.cpu.ncore=2\ndisk.dataPartition.size=4096M\n' >> "${ANDROID_AVD_HOME:-$HOME/.android/avd}/duo2.avd/config.ini"
nohup emulator -avd duo2 -port 5556 -no-snapshot -no-window -gpu swiftshader_indirect -noaudio -no-boot-anim -camera-back none > "$OUT/emulator2.log" 2>&1 &
timeout 420 adb -s $B wait-for-device shell 'while [ "$(getprop sys.boot_completed)" != 1 ]; do sleep 2; done'

for d in $A $B; do
  for s in window_animation_scale transition_animation_scale animator_duration_scale; do adb -s $d shell settings put global $s 0; done
  adb -s $d shell settings put global hide_error_dialogs 1 || true
  adb -s $d shell settings put secure anr_show_background 0 || true
  # L'écran d'accueil d'Android se fige sous charge et sa fenêtre d'erreur couvre l'app : il ne sert pas ici.
  adb -s $d shell pm disable-user --user 0 com.google.android.apps.nexuslauncher || true
  adb -s $d install -r build/app/outputs/flutter-apk/app-debug.apk
  adb -s $d shell pm grant $PKG android.permission.POST_NOTIFICATIONS || true
done
adb devices -l
for d in $A $B; do echo "== $d : Android $(adb -s $d shell getprop ro.build.version.release), $(adb -s $d shell wm size | tr -d '\r'), $(adb -s $d shell wm density | tr -d '\r')"; done

TAG=$(date +%s | tail -c 7)
priv() { adb -s "$1" shell run-as $PKG cat "cache/$2" 2>/dev/null | tr -d '\r' || true; }
start() { # appareil rôle
  adb -s "$1" shell "run-as $PKG sh -c 'mkdir -p cache; rm -f cache/e2e_step cache/e2e_result; echo $2:$TAG > cache/duo'"
  adb -s "$1" logcat -c || true
  adb -s "$1" shell am start -n $PKG/.MainActivity
}
start $A alice
start $B bruno

# Suivi des deux téléphones : captures par étape, coupures de réseau demandées, résultats.
watch_device() { # appareil rôle
  local d=$1 last= end=$((SECONDS + 1500)) s f
  while [ $SECONDS -lt $end ]; do
    s=$(priv "$d" e2e_step | tr -cd 'a-z0-9-')
    case "$s" in
      fin) break ;;
      cmd-reseau-off) [ "$last" = "$s" ] || { echo "[$2] réseau coupé"; adb -s "$d" shell cmd connectivity airplane-mode enable; } ;;
      cmd-reseau-on) [ "$last" = "$s" ] || { echo "[$2] réseau rétabli"; adb -s "$d" shell cmd connectivity airplane-mode disable; } ;;
      ?*)
        [ "$last" = "$s" ] || [ "$s" = transition ] || echo "[$2] $(date +%T) $s"
        f="$OUT/frames/$2-$(date +%s)-${s}.png"
        adb -s "$d" exec-out screencap -p > "$f" 2>/dev/null || rm -f "$f" ;;
    esac
    last=$s
    sleep 2
  done
  priv "$d" e2e_result > "$OUT/result-$2.txt"
  adb -s "$d" logcat -d > "$OUT/logcat-$2.txt" || true
}
watch_device $A alice & W1=$!
watch_device $B bruno & W2=$!
wait $W1 $W2 || true

for step in $(ls "$OUT/frames" | sed -E 's/^[a-z]+-[0-9]+-(.*)\.png$/\1/' | sort -u | grep -v '^transition$'); do
  cp "$(ls "$OUT/frames/"*"-$step.png" | sort | tail -1)" "$OUT/steps/$step.png"
done
# Montage : les deux téléphones côte à côte, une image toutes les deux secondes environ, donc en accéléré.
python3 tool/e2e_duo_video.py "$OUT/frames" "$OUT/duo.mp4" || echo "montage vidéo impossible"
for f in "$OUT/steps/"*.png "$OUT/duo.mp4"; do [ -f "$f" ] && echo "E2E_IMG $(basename "$f") $(base64 -w0 "$f")"; done

ok=0
for r in alice bruno; do
  echo "== résultat $r"; cat "$OUT/result-$r.txt"; echo
  [ "$(cat "$OUT/result-$r.txt")" = ok ] || { ok=1; grep -E "flutter|FATAL|AndroidRuntime" "$OUT/logcat-$r.txt" | tail -40 || true; }
done
adb -s $B emu kill || true
exit $ok
