import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/foundation.dart' show kReleaseMode, LicenseRegistry, LicenseEntryWithLineBreaks;
import 'seuil.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'app.dart';
import 'design/appearance.dart';
import 'core/settings/app_settings.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(() async* {
    for (final family in ['Sora', 'AtkinsonHyperlegible']) {
      final license = await rootBundle.loadString('assets/fonts/OFL-${family.toLowerCase()}.txt');
      yield LicenseEntryWithLineBreaks([family], license);
    }
  });
  await initializeDateFormatting('fr_FR');
  final prefs = await SharedPreferences.getInstance();
  if ((kReleaseMode || !const bool.fromEnvironment('SEUIL_ARCHIVE')) && prefs.getBool('demo') == true) {
    await prefs.remove('demo');
  }
  runApp(ProviderScope(
    // Pas de nouvelles tentatives silencieuses : les erreurs s'affichent avec un bouton « Réessayer ».
    retry: (_, _) => null,
    overrides: [
      sharedPrefsProvider.overrideWithValue(prefs),
      seuilProvider.overrideWithValue(kReleaseMode || !const bool.fromEnvironment('SEUIL_ARCHIVE')),
    ],
    child: Consumer(builder: (_, ref, _) => ref.watch(seuilProvider)
        ? const SeuilRoot()
        : const UnlimitedApp()),
  ));
}
