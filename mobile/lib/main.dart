import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/foundation.dart' show kReleaseMode;
import 'seuil.dart';
import 'app.dart';
import 'core/settings/app_settings.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeDateFormatting('fr_FR');
  final prefs = await SharedPreferences.getInstance();
  runApp(ProviderScope(
    // Pas de nouvelles tentatives silencieuses : les erreurs s'affichent avec un bouton « Réessayer ».
    retry: (_, _) => null,
    overrides: [
      sharedPrefsProvider.overrideWithValue(prefs),
      seuilProvider.overrideWithValue(kReleaseMode || !const bool.fromEnvironment('SEUIL_ARCHIVE')),
    ],
    child: const UnlimitedApp(),
  ));
}
