import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../app.dart';
import '../core/auth/auth_controller.dart';
import '../core/settings/app_settings.dart';
import '../features/outing/outing_controller.dart';
import 'day_picker.dart';
import 'theme.dart';

Brightness scheduledLight(DateTime local) =>
    local.hour >= 7 && local.hour < 20 ? Brightness.light : Brightness.dark;

/// Heure civile locale. Reconstruire le lendemain évite un décalage au changement d’heure.
DateTime nextBoundary(DateTime local) => DateTime(
  local.year, local.month, local.day + (local.hour >= 20 ? 1 : 0),
  local.hour < 7 || local.hour >= 20 ? 7 : 20,
);

/// Une modification manuelle est volontaire. Seule la bascule horaire attend la fin.
Brightness resolveLight(String mode, DateTime local, Brightness? held) => switch (mode) {
  'light' => Brightness.light,
  'dark' => Brightness.dark,
  _ => held ?? scheduledLight(local),
};

class SeuilRoot extends ConsumerWidget {
  final DateTime Function()? clock;
  const SeuilRoot({super.key, this.clock});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final first = ref.watch(settingsProvider.select((s) => s.calmDay == null));
    if (!first) return _Schedule(clock ?? DateTime.now);
    return MaterialApp(
      title: 'SEUIL',
      debugShowCheckedModeBanner: false,
      locale: const Locale('fr', 'FR'),
      supportedLocales: const [Locale('fr', 'FR')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate,
      ],
      theme: buildTheme(brightness: Brightness.light, seuil: true,
        highContrast: MediaQuery.highContrastOf(context), reduceMotion: MediaQuery.disableAnimationsOf(context)),
      home: const DayPicker(first: true),
    );
  }
}

class _Schedule extends ConsumerStatefulWidget {
  final DateTime Function() clock;
  const _Schedule(this.clock);
  @override
  ConsumerState<_Schedule> createState() => _ScheduleState();
}

class _ScheduleState extends ConsumerState<_Schedule> with WidgetsBindingObserver {
  static const _key = 'seuil.heldNight';
  Timer? _timer;
  Brightness? _held;
  Brightness? _shown;

  @override
  void initState() {
    super.initState();
    final saved = ref.read(sharedPrefsProvider).getBool(_key);
    if (saved != null) _held = saved ? Brightness.dark : Brightness.light;
    WidgetsBinding.instance.addObserver(this);
    _arm();
  }

  void _arm() {
    _timer?.cancel();
    final now = widget.clock();
    _timer = Timer(nextBoundary(now).difference(now), _tick);
  }

  void _tick() {
    if (!mounted) return;
    _arm();
    setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _tick();
      if (_held != null && ref.read(authProvider).status == AuthStatus.signedIn) {
        unawaited(ref.read(outingProvider.notifier).reload());
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  void _remember(Brightness? next) {
    if (next == _held) return;
    _held = next;
    // Aucun lieu, identifiant ou horaire dans les préférences.
    final prefs = ref.read(sharedPrefsProvider);
    unawaited(next == null ? prefs.remove(_key) : prefs.setBool(_key, next == Brightness.dark));
  }

  @override
  Widget build(BuildContext context) {
    final mode = ref.watch(settingsProvider.select((s) => s.theme));
    final auth = ref.watch(authProvider.select((s) => s.status));
    final now = widget.clock();
    if (auth == AuthStatus.signedOut) _remember(null);
    if (auth == AuthStatus.signedIn) {
      final current = ref.watch(outingProvider);
      // Une erreur réseau ou un rechargement ne termine pas une sortie.
      if (current.hasValue) {
        final active = current.value?.session?.active == true;
        _remember(active ? (_held ?? _shown ?? scheduledLight(now)) : null);
      }
    }
    final effective = resolveLight(mode, now, _held);
    if (_held != null) _remember(effective);
    _shown = effective;
    return UnlimitedApp(appearance: effective);
  }
}
