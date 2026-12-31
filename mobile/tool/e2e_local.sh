#!/usr/bin/env bash
# Répétition locale d'un parcours integration_test SANS émulateur : même code, même API réelle, écran Flutter simulé.
# Sert à mettre au point un parcours en deux minutes. Ne remplace pas l'émulateur et ne doit jamais être présenté comme tel.
# Usage : e2e_local.sh duo_test.dart [rôle:étiquette]   (API locale démarrée sur le port 3000)
set -euo pipefail
cd "$(dirname "$0")/.."
name=$1; duo=${2:-}
dir=test/e2e_local_${duo%%:*}
rm -rf "$dir"; mkdir -p "$dir"; trap 'rm -rf "$dir"' EXIT
for f in support.dart "$name"; do sed "s/10\.0\.2\.2/127.0.0.1/g" "integration_test/$f" > "$dir/$f"; done
python3 - "$dir/$name" <<'P'
import sys
p = sys.argv[1]; s = open(p).read()
s = s.replace("import 'package:integration_test/integration_test.dart';\n", "")
s = s.replace("  IntegrationTestWidgetsFlutterBinding.ensureInitialized();\n", """  LiveTestWidgetsFlutterBinding();
  HttpOverrides.global = null;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final dossiers = Directory.systemTemp.createTempSync('e2e-').path;
    TestWidgetsFlutterBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (_) async => dossiers);
    final view = TestWidgetsFlutterBinding.instance.platformDispatcher.views.first;
    view.physicalSize = const Size(1080, 2400);
    view.devicePixelRatio = 2.625;
  });
""")
if "import 'dart:io';" not in s: s = s.replace("import 'package:", "import 'dart:io';\nimport 'package:", 1)
if 'services.dart' not in s: s = s.replace("import 'package:", "import 'package:flutter/services.dart';\nimport 'package:", 1)
if 'flutter_secure_storage.dart' not in s: s = s.replace("import 'package:", "import 'package:flutter_secure_storage/flutter_secure_storage.dart';\nimport 'package:", 1)
if 'shared_preferences.dart' not in s: s = s.replace("import 'package:", "import 'package:shared_preferences/shared_preferences.dart';\nimport 'package:", 1)
open(p, 'w').write(s)
P
[ -n "$duo" ] && export DUO=$duo
flutter test "$dir/$name" --dart-define=API_URL=http://127.0.0.1:3000 --timeout 30m
