import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'env_config.dart';

/// URL de l'API par défaut : surchargeable à la compilation (--dart-define=API_URL=...)
/// et à l'exécution depuis l'écran de connexion (utile pour tester un APK sur un réseau local).
const kDefaultApiUrl = String.fromEnvironment('API_URL', defaultValue: 'http://10.0.2.2:3000');

/// Sections du tableau de bord, réordonnables et masquables (sans glisser-déposer).
/// Mode autonomie maximale : tailles de zone tactile proposées (dp).
const kTouchSizes = [48, 64, 80];

/// Raccourcis favoris (Accueil, mode autonomie) : choisis et ordonnés par la personne, sans glisser-déposer.
const kDefaultShortcuts = ['day', 'planning', 'copilot', 'together'];

const kHomeSections = ['planner', 'today', 'together', 'setup', 'events', 'day', 'pass', 'plans', 'mobility', 'reminders', 'recommended'];

class AppSettings {
  final String apiUrl;
  final List<String> homeOrder;
  final Set<String> hiddenSections;
  final bool exploreMapFirst;
  final bool reduceMotion;
  final bool largeText;
  final bool highContrast;
  final String theme; // system | light | dark
  /// Notifications Together sur cet appareil : désactivées tant que la personne ne les active pas.
  final bool togetherAlerts;
  /// Mode autonomie maximale (motricité réduite) : grandes cibles, raccourcis, commande vocale.
  final bool autonomy;
  /// Taille minimale des zones tactiles choisie (48, 64 ou 80 dp).
  final int touchSize;
  final List<String> shortcuts;

  /// Mode essai : données fictives embarquées, aucun serveur (jamais proposé en production).
  final bool demo;

  /// Taille effective : au moins 64 dp en mode autonomie.
  double get minTap => (autonomy && touchSize < 64 ? 64 : touchSize).toDouble();

  const AppSettings({
    required this.apiUrl,
    required this.homeOrder,
    required this.hiddenSections,
    required this.exploreMapFirst,
    required this.reduceMotion,
    required this.largeText,
    required this.highContrast,
    required this.theme,
    this.togetherAlerts = false,
    this.autonomy = false,
    this.touchSize = 48,
    this.shortcuts = kDefaultShortcuts,
    this.demo = false,
  });

  static const defaults = AppSettings(
    apiUrl: kDefaultApiUrl,
    homeOrder: kHomeSections,
    hiddenSections: {},
    exploreMapFirst: false,
    reduceMotion: false,
    largeText: false,
    highContrast: false,
    theme: 'system',
  );

  AppSettings copyWith({
    String? apiUrl,
    List<String>? homeOrder,
    Set<String>? hiddenSections,
    bool? exploreMapFirst,
    bool? reduceMotion,
    bool? largeText,
    bool? highContrast,
    String? theme,
    bool? togetherAlerts,
    bool? autonomy,
    int? touchSize,
    List<String>? shortcuts,
    bool? demo,
  }) =>
      AppSettings(
        apiUrl: apiUrl ?? this.apiUrl,
        homeOrder: homeOrder ?? this.homeOrder,
        hiddenSections: hiddenSections ?? this.hiddenSections,
        exploreMapFirst: exploreMapFirst ?? this.exploreMapFirst,
        reduceMotion: reduceMotion ?? this.reduceMotion,
        largeText: largeText ?? this.largeText,
        highContrast: highContrast ?? this.highContrast,
        theme: theme ?? this.theme,
        togetherAlerts: togetherAlerts ?? this.togetherAlerts,
        autonomy: autonomy ?? this.autonomy,
        touchSize: touchSize ?? this.touchSize,
        shortcuts: shortcuts ?? this.shortcuts,
        demo: demo ?? this.demo,
      );
}

final sharedPrefsProvider = Provider<SharedPreferences>((ref) => throw UnimplementedError('override in main'));

class SettingsController extends Notifier<AppSettings> {
  SharedPreferences get _p => ref.read(sharedPrefsProvider);

  @override
  AppSettings build() {
    final p = _p;
    final order = p.getStringList('homeOrder');
    return AppSettings(
      // En production, l'adresse compilée fait foi : une valeur enregistrée est ignorée.
      apiUrl: EnvPolicy.current.allowsServerOverride ? (p.getString('apiUrl') ?? kDefaultApiUrl) : kDefaultApiUrl,
      // Ordre personnalisé conservé ; les nouvelles sections (mises à jour) sont ajoutées à leur place par défaut.
      homeOrder: order == null ? kHomeSections : _mergeOrder(order),
      hiddenSections: (p.getStringList('hiddenSections') ?? const []).toSet(),
      exploreMapFirst: p.getBool('exploreMapFirst') ?? false,
      reduceMotion: p.getBool('reduceMotion') ?? false,
      largeText: p.getBool('largeText') ?? false,
      highContrast: p.getBool('highContrast') ?? false,
      theme: p.getString('theme') ?? 'system',
      togetherAlerts: p.getBool('togetherAlerts') ?? false,
      autonomy: p.getBool('autonomy') ?? false,
      touchSize: kTouchSizes.contains(p.getInt('touchSize')) ? p.getInt('touchSize')! : 48,
      shortcuts: p.getStringList('shortcuts') ?? kDefaultShortcuts,
      demo: EnvPolicy.current.allowsServerOverride && (p.getBool('demo') ?? false),
    );
  }

  Future<void> update(AppSettings s) async {
    state = s;
    await _p.setString('apiUrl', s.apiUrl);
    await _p.setStringList('homeOrder', s.homeOrder);
    await _p.setStringList('hiddenSections', s.hiddenSections.toList());
    await _p.setBool('exploreMapFirst', s.exploreMapFirst);
    await _p.setBool('reduceMotion', s.reduceMotion);
    await _p.setBool('largeText', s.largeText);
    await _p.setBool('highContrast', s.highContrast);
    await _p.setString('theme', s.theme);
    await _p.setBool('togetherAlerts', s.togetherAlerts);
    await _p.setBool('autonomy', s.autonomy);
    await _p.setInt('touchSize', s.touchSize);
    await _p.setStringList('shortcuts', s.shortcuts);
    await _p.setBool('demo', s.demo);
  }

  /// Déplace un raccourci d'un cran (boutons Monter / Descendre).
  Future<void> moveShortcut(String id, int delta) async {
    final list = [...state.shortcuts];
    final i = list.indexOf(id);
    final j = i + delta;
    if (i < 0 || j < 0 || j >= list.length) return;
    list.removeAt(i);
    list.insert(j, id);
    await update(state.copyWith(shortcuts: list));
  }

  Future<void> toggleShortcut(String id) async {
    final list = [...state.shortcuts];
    list.contains(id) ? list.remove(id) : list.add(id);
    await update(state.copyWith(shortcuts: list));
  }

  /// Déplace une section d'un cran (alternative accessible au glisser-déposer).
  Future<void> moveSection(String id, int delta) async {
    final list = [...state.homeOrder];
    final i = list.indexOf(id);
    final j = i + delta;
    if (i < 0 || j < 0 || j >= list.length) return;
    list.removeAt(i);
    list.insert(j, id);
    await update(state.copyWith(homeOrder: list));
  }

  Future<void> toggleSection(String id) async {
    final hidden = {...state.hiddenSections};
    hidden.contains(id) ? hidden.remove(id) : hidden.add(id);
    await update(state.copyWith(hiddenSections: hidden));
  }
}

final settingsProvider = NotifierProvider<SettingsController, AppSettings>(SettingsController.new);

List<String> _mergeOrder(List<String> saved) {
  final out = saved.where(kHomeSections.contains).toList();
  for (var i = 0; i < kHomeSections.length; i++) {
    final id = kHomeSections[i];
    if (out.contains(id)) continue;
    // Insère après la section qui la précède par défaut.
    final prev = i == 0 ? -1 : out.indexOf(kHomeSections[i - 1]);
    out.insert(prev + 1, id);
  }
  return out;
}
