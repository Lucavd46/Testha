import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'core/launch/launch_bridge.dart';
import 'core/settings/app_settings.dart';
import 'design/theme.dart';
import 'design/widgets/focus_ring.dart';
import 'features/together/activity.dart';
import 'router.dart';

/// Thème gardé tant que ses réglages ne changent pas : le recréer à chaque image (ouverture du clavier)
/// reconstruisait tous les écrans.
((Brightness, bool, bool, double), ThemeData)? _theme;
ThemeData _themeFor(Brightness brightness, {required bool contrast, required bool reduce, required double minTap}) {
  final key = (brightness, contrast, reduce, minTap);
  if (_theme?.$1 != key) _theme = (key, buildTheme(brightness: brightness, highContrast: contrast, reduceMotion: reduce, minTap: minTap));
  return _theme!.$2;
}

class UnlimitedApp extends ConsumerWidget {
  const UnlimitedApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(settingsProvider);
    final router = ref.watch(routerProvider);
    return MaterialApp.router(
      title: 'UNLIMITED',
      debugShowCheckedModeBanner: false,
      routerConfig: router,
      locale: const Locale('fr', 'FR'),
      supportedLocales: const [Locale('fr', 'FR')],
      localizationsDelegates: const [GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
      themeMode: switch (s.theme) { 'light' => ThemeMode.light, 'dark' => ThemeMode.dark, _ => ThemeMode.system },
      builder: (context, child) {
        final mq = MediaQuery.of(context);
        // Respecte les réglages système (taille du texte, animations, contraste) et les préférences UNLIMITED.
        final reduce = s.reduceMotion || mq.disableAnimations;
        final contrast = s.highContrast || mq.highContrast;
        final brightness = switch (s.theme) { 'light' => Brightness.light, 'dark' => Brightness.dark, _ => mq.platformBrightness };
        return Theme(
          data: _themeFor(brightness, contrast: contrast, reduce: reduce, minTap: s.minTap),
          child: MediaQuery(
            data: mq.copyWith(
              disableAnimations: reduce,
              textScaler: s.largeText ? TextScaler.linear(mq.textScaler.scale(1) * 1.3) : mq.textScaler,
            ),
            child: FocusRing(child: LaunchBridge(child: TogetherWatcher(child: child!))),
          ),
        );
      },
    );
  }
}
