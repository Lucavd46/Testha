import 'package:flutter/services.dart' show SystemUiOverlayStyle;
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'core/launch/launch_bridge.dart';
import 'core/settings/app_settings.dart';
import 'design/theme.dart';
import 'design/tokens.dart';
import 'design/widgets/focus_order.dart';
import 'design/widgets/focus_ring.dart';
import 'design/widgets/touch_filter.dart';
import 'features/together/activity.dart';
import 'router.dart';
import 'seuil.dart';

/// Thème gardé tant que ses réglages ne changent pas : le recréer à chaque image (ouverture du clavier)
/// reconstruisait tous les écrans.
((Brightness, bool, bool, double, String, bool, bool, bool, bool), ThemeData)? _theme;
ThemeData _themeFor(Brightness brightness, {required bool seuil, required bool contrast, required bool reduce, required bool large, required AppSettings s}) {
  final key = (brightness, contrast, reduce, s.minTap, s.hand, s.simplified, large, seuil, s.calm);
  if (_theme?.$1 != key) _theme = (key, buildTheme(seuil: seuil, brightness: brightness, highContrast: contrast, reduceMotion: reduce, minTap: s.minTap, hand: Hand.parse(s.hand), simplified: s.simplified || (seuil && brightness == Brightness.light && s.calm), calmDay: s.calm, largeText: large));
  return _theme!.$2;
}

final _order = PageOrderPolicy();

class UnlimitedApp extends ConsumerWidget {
  final Brightness? appearance;
  const UnlimitedApp({super.key, this.appearance});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(settingsProvider);
    final router = ref.watch(routerProvider);
    return MaterialApp.router(
      title: 'SEUIL',
      debugShowCheckedModeBanner: false,
      routerConfig: router,
      locale: const Locale('fr', 'FR'),
      supportedLocales: const [Locale('fr', 'FR')],
      localizationsDelegates: const [GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
      themeAnimationDuration: Duration.zero,
      themeMode: appearance != null ? (appearance == Brightness.dark ? ThemeMode.dark : ThemeMode.light) : switch (s.theme) { 'light' => ThemeMode.light, 'dark' => ThemeMode.dark, _ => ThemeMode.system },
      builder: (context, child) {
        final mq = MediaQuery.of(context);
        // Respecte les réglages système (taille du texte, animations, contraste) et les préférences SEUIL.
        final reduce = s.reduceMotion || mq.disableAnimations;
        final contrast = s.highContrast || mq.highContrast;
        final scaler = s.largeText ? TextScaler.linear(mq.textScaler.scale(1) * 1.3) : mq.textScaler;
        final brightness = appearance ?? switch (s.theme) { 'light' => Brightness.light, 'dark' => Brightness.dark, _ => mq.platformBrightness };
        final pages = FocusTraversalGroup(policy: _order, child: child!);
        final seuil = ref.watch(seuilProvider);
        final content = seuil
            ? AnnotatedRegion<SystemUiOverlayStyle>(
                value: brightness == Brightness.dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
                child: pages,
              )
            : TogetherWatcher(child: pages);
        return AnimatedTheme(
          duration: !seuil || contrast || reduce ? Duration.zero : const Duration(milliseconds: 220),
          curve: Curves.easeInOut,
          data: _themeFor(brightness, seuil: seuil, contrast: contrast, reduce: reduce, large: scaler.scale(10) >= 15, s: s),
          child: MediaQuery(
            data: mq.copyWith(
              disableAnimations: reduce,
              textScaler: scaler,
              // App en français : sur un téléphone réglé en 12 h, le choix de l'heure refusait « 22 ».
              alwaysUse24HourFormat: true,
            ),
            child: FocusRing(child: TouchFilter(repeatDelay: s.repeatDelay, holdDelay: s.holdDelay, child: LaunchBridge(child: content))),
          ),
        );
      },
    );
  }
}
