#!/usr/bin/env bash
# Parcours E2E sur émulateur Android (lancé par la CI dans android-emulator-runner).
# Usage : e2e_android.sh [app|together|vagues]   (« app » : parcours général ; « together » : Together, puis petit écran)
# Prérequis : API SEUIL joignable sur l'hôte au port 3000 (10.0.2.2 depuis l'émulateur).
set -euo pipefail
# Quoi qu'il arrive, arrêter ce qui tourne en arrière-plan : sinon le job GitHub attend sa limite de 45 minutes.
trap 'kill $(jobs -p) 2>/dev/null || true' EXIT
cd "$(dirname "$0")/.."
SUITE=${1:-app}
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
# Journal système en continu (erreurs seulement) : lisible même si l'émulateur s'arrête en cours de route.
(adb logcat -v brief '*:E' > "$OUT/logcat-live.txt" 2>/dev/null || true) &
LOGCAT_PID=$!

# Appuie sur le premier élément de l'écran dont le texte ou la description correspond. Renvoie 1 s'il n'y est pas.
tap_node() {
  adb shell uiautomator dump /sdcard/e2e_ui.xml >/dev/null 2>&1 || return 1
  local b
  b=$(adb shell cat /sdcard/e2e_ui.xml | tr '>' '\n' | grep -E "$1" | head -1 | grep -o 'bounds="\[[0-9]*,[0-9]*\]\[[0-9]*,[0-9]*\]"' | grep -o '[0-9]*' | tr '\n' ' ')
  [ -n "$b" ] || return 1
  set -- $b
  adb shell input tap $((($1 + $3) / 2)) $((($2 + $4) / 2))
}
capture() { adb exec-out screencap -p > "$OUT/frames/$1-$(date +%s).png" 2>/dev/null || true; }

# Lance un parcours et prend, côté hôte, une capture toutes les 2 s nommée d'après l'étape annoncée par le test.
status=0
run_target() {
  adb shell run-as app.unlimited.unlimited rm -f cache/e2e_step 2>/dev/null || true
  (
    while true; do
      s=$(adb shell run-as app.unlimited.unlimited cat cache/e2e_step 2>/dev/null | tr -cd 'a-z0-9-' || true)
      [ "$s" = "fin" ] && break
      # Réseau commandé par le parcours. adb n'en dépend pas ; répéter la commande est sans effet.
      case "$s" in
        cmd-avion) adb shell cmd connectivity airplane-mode enable || true; sleep 1; continue ;;
        cmd-reseau) adb shell cmd connectivity airplane-mode disable || true; sleep 1; continue ;;
        # Boîte d'Android « Ajouter à l'écran d'accueil » : répéter est sans effet une fois la boîte fermée.
        cmd-confirmer-widget) capture f2803-boite-android; tap_node '(text="(Add|Ajouter)[^"?]*"[^>]*class="android.widget.Button")' || true; sleep 2; continue ;;
        # Accueil du téléphone, capture du vrai widget, puis un appui dessus. Une seule fois.
        cmd-accueil-widget)
          if [ "${did:-}" != "$s" ]; then
            did=$s
            adb shell input keyevent KEYCODE_HOME; sleep 6; capture f2805-accueil-du-telephone
            tap_node 'content-desc="[^"]*ouvrir dans SEUIL' || { echo "Widget introuvable sur l'écran d'accueil"; adb shell am start -n app.unlimited.unlimited/.MainActivity; }
          fi
          sleep 1; continue ;;
        cmd-voir-accueil)
          if [ "${did:-}" != "$s" ]; then
            did=$s
            adb shell input keyevent KEYCODE_HOME; sleep 3; capture f2808-accueil-apres-deconnexion
            adb shell am start -n app.unlimited.unlimited/.MainActivity >/dev/null 2>&1 || true
          fi
          sleep 1; continue ;;
        cmd-fuseau-tokyo) adb shell cmd alarm set-timezone Asia/Tokyo || true; sleep 1; continue ;;
        cmd-fuseau-retour) adb shell cmd alarm set-timezone Europe/Paris || true; sleep 1; continue ;;
        # Mot de passe oublié : le code est créé hors de l'application, comme par l'équipe, puis déposé pour le parcours. Une seule fois.
        cmd-code)
          if [ "${did:-}" != "$s" ]; then
            did=$s
            code=$(cd ../backend && node dist/src/scripts/resetCode.js oubli-e2e@test.invalid | sed -n 's/^Code : //p')
            [ -n "$code" ] || echo "Aucun code créé"
            adb shell "run-as app.unlimited.unlimited sh -c 'echo $code > cache/e2e_code'"
          fi
          sleep 1; continue ;;
        cmd-sans-position) adb shell settings put secure location_mode 0 || true; sleep 1; continue ;;
      esac
      if [ -n "$s" ]; then
        f="$OUT/frames/${s}-$(date +%s).png"
        adb exec-out screencap -p > "$f" 2>/dev/null || rm -f "$f"
      fi
      sleep 2
    done
  ) &
  local shots=$!
  # Les tests ne peuvent pas répondre à la boîte système « Autoriser les notifications ? » : autorisation accordée
  # ici si demandé, en boucle car l'application est (ré)installée en cours de route.
  local grants=
  if [ "${2:-}" = notifications ]; then
    (while true; do adb shell pm grant app.unlimited.unlimited android.permission.POST_NOTIFICATIONS >/dev/null 2>&1 || true; sleep 5; done) &
    grants=$!
  fi
  # Les scénarios historiques restent joués sur leur navigation d'origine.
  local archive=true
  if [ "$1" = seuil_test.dart ]; then archive=false; fi
  flutter test "integration_test/$1" --dart-define=SEUIL_ARCHIVE="$archive" -d emulator-5554 \
    --dart-define=API_URL=http://10.0.2.2:3000 2>&1 | tee -a "$OUT/flutter-test.log" || {
    status=$?
    # Parcours en échec : dernier écran vu et dernières réponses de l'API, lisibles dans le journal.
    last=$(ls -t "$OUT/frames/"*.png 2>/dev/null | head -1 || true)
    [ -n "$last" ] && cp "$last" "$OUT/steps/echec-${1%_test.dart}.png"
    echo "== Dernières requêtes de l'API ($1) =="
    grep -ao '"method":"[A-Z]*","url":"[^"?]*\|"statusCode":[0-9]*' "$OUT/../../../api.log" 2>/dev/null | tail -40 || true
  }
  sleep 3
  kill "$shots" $grants 2>/dev/null || true
  adb shell cmd connectivity airplane-mode disable >/dev/null 2>&1 || true
}

if [ "$SUITE" = together ]; then
  run_target together_journey_test.dart
  run_target together_v4_test.dart notifications
  # Vague 4 : mesure de modération, règles et réexamen (captures s01 à s05).
  run_target together_safety_test.dart
  # Vague 7 : espace de modération (captures y01 à y07).
  run_target moderation_workspace_test.dart
  # Petit écran (360 × 640 dp) et taille de texte Android maximale (200 %).
  adb shell wm size 720x1280
  adb shell wm density 320
  adb shell settings put system font_scale 2.0
  sleep 3
  run_target together_small_test.dart
  adb shell settings put system font_scale 1.0
  adb shell wm size reset
  adb shell wm density reset
elif [ "$SUITE" = vagues ]; then
  # Feuille de route F8 à F14 : un parcours par vague (captures fNNx).
  run_target outing_check_test.dart
  run_target venue_questions_test.dart
  run_target outing_session_test.dart
  run_target group_meets_test.dart
  run_target ideas_test.dart
  run_target plan_edit_test.dart
  run_target field_reports_test.dart
elif [ "$SUITE" = vagues2 ]; then
  # Suite de la feuille de route, à partir de F16 : lot séparé pour rester sous la limite de durée.
  run_target help_test.dart
  run_target common_slot_test.dart
  run_target spontaneous_test.dart
  # F19 : captures f1901 à f1910, avec une vraie coupure par le mode avion.
  run_target trips_test.dart
  # F20 : captures f2001 à f2008.
  run_target lodgings_test.dart
  # F21 : captures f2101 à f2107.
  run_target requests_test.dart
  # F22 : captures f2201 à f2207.
  run_target accesses_test.dart
  # F23 : captures f2301 à f2308.
  run_target equipment_test.dart
  # F24 : captures f2401 à f2407.
  run_target say_test.dart
elif [ "$SUITE" = vagues3 ]; then
  # F25 et suite : troisième lot, le deuxième durait déjà 35 minutes.
  # F25 : captures f2501 à f2508.
  run_target pieces_test.dart
  # F26 : captures f2601 à f2609.
  run_target homes_test.dart
  # F27 : captures f2701 à f2708.
  run_target costs_test.dart
  # F28 : captures f2801 à f2809, vrai widget posé sur l'écran d'accueil.
  run_target widget_test.dart
  # F29 : captures f2901 à f2908.
  run_target linked_changes_test.dart
else
  run_target app_test.dart
  # Bêta : arrivée d'une personne, affichage simplifié, avis, mot de passe oublié (captures b101 à b111).
  run_target beta_test.dart
  # Vague 3 : démarches, Copilot 3.0, mode autonomie (captures w01 à w08).
  run_target wave3_journey_test.dart
  # Vague 7 : sortie en fauteuil électrique (captures x01 à x09). En dernier : dépose un signalement fictif.
  run_target wheelchair_journey_test.dart
  run_target seuil_test.dart
  # Widget d'écran d'accueil (mode autonomie) : le système le connaît-il ? Information seulement
  # (l'appli peut avoir été désinstallée par flutter test) ; le parcours lui-même est couvert par test/launch_widget_test.dart.
  if adb shell cmd package query-receivers --components -a android.appwidget.action.APPWIDGET_UPDATE 2>/dev/null | grep -q ShortcutsWidgetProvider; then
    echo "WIDGET_PROVIDER présent"
  else
    echo "WIDGET_PROVIDER non trouvé (application peut-être désinstallée)"
  fi
fi
adb logcat -d > "$OUT/logcat.txt" || true
kill "$LOGCAT_PID" 2>/dev/null || true
# Diagnostic : plantages natifs ou Flutter vus avant un éventuel arrêt de l'émulateur.
echo "== Erreurs système (extrait) =="
grep -E "F/|FATAL|libc|Impeller|flutter|DEBUG" "$OUT/logcat-live.txt" | tail -60 || true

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
