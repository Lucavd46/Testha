import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'tokens.dart';

class UnlimitedTheme extends ThemeExtension<UnlimitedTheme> {
  final Palette palette;
  /// Style « premium » (surfaces tonales, ombres douces) ; désactivé en contraste élevé (fonds unis, contours nets).
  final bool glass;
  final bool reduceMotion;
  final Brightness brightness;
  /// Zone tactile minimale effective (48 dp, ou davantage en mode autonomie maximale).
  final double minTap;
  /// Main utilisée : côté de l'action principale.
  final Hand hand;
  /// Affichage simplifié (option du mode autonomie) : l'essentiel d'abord, le reste derrière « Voir plus ».
  final bool simplified;
  const UnlimitedTheme({required this.palette, required this.glass, required this.reduceMotion, this.brightness = Brightness.light, this.minTap = kMinTap, this.hand = Hand.none, this.simplified = false});

  /// Action principale : 56 dp, ou la taille choisie si elle est plus grande.
  /// Boutons icônes : suivent la taille choisie, plafonnés à 64 dp pour que quatre tiennent dans une barre.
  double get iconTap => iconTapFor(minTap);

  double get primaryTap => minTap > kPrimaryTap ? minTap : kPrimaryTap;

  Duration get motion => reduceMotion ? Duration.zero : const Duration(milliseconds: 220);
  bool get isDark => brightness == Brightness.dark;

  /// Ombre douce des cartes en mode clair ; en sombre, la profondeur vient des surfaces étagées.
  List<BoxShadow> get cardShadow => !glass || isDark
      ? const []
      : [BoxShadow(color: const Color(0xFF2A2350).withValues(alpha: 0.07), blurRadius: 18, offset: const Offset(0, 6))];

  /// Dégradé signature (iris → lagon), réservé aux en-têtes ; le texte posé dessus reste blanc/encre contrôlé.
  LinearGradient get signature => LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: isDark ? const [Color(0xFF2B2370), Color(0xFF0F4F49)] : const [Color(0xFF4B36D6), Color(0xFF09665B)],
      );

  @override
  UnlimitedTheme copyWith({Palette? palette, bool? glass, bool? reduceMotion}) =>
      UnlimitedTheme(palette: palette ?? this.palette, glass: glass ?? this.glass, reduceMotion: reduceMotion ?? this.reduceMotion, brightness: brightness, minTap: minTap, hand: hand, simplified: simplified);

  @override
  UnlimitedTheme lerp(UnlimitedTheme? other, double t) => t < 0.5 ? this : (other ?? this);
}

double iconTapFor(double minTap) => minTap > 64 ? 64 : minTap;

extension UnlimitedContext on BuildContext {
  UnlimitedTheme get u => Theme.of(this).extension<UnlimitedTheme>()!;
  Palette get palette => u.palette;

  /// Vrai en affichage simplifié : ne montrer que l'essentiel et mettre le reste dans `MoreContent`.
  bool get simplified => u.simplified;

  /// Main qui tient le téléphone (voir `HandRow`, `BottomActionBar`).
  Hand get hand => u.hand;

  /// Feuilles et dialogues : aucune animation si la personne les réduit.
  AnimationStyle? get motionStyle => u.reduceMotion ? AnimationStyle.noAnimation : null;
}

ThemeData buildTheme({required Brightness brightness, required bool highContrast, required bool reduceMotion, double minTap = kMinTap, Hand hand = Hand.none, bool simplified = false, bool largeText = false, bool seuil = false, bool? calmDay}) {
  final primaryTap = minTap > kPrimaryTap ? minTap : kPrimaryTap;
  final p = highContrast
      ? (brightness == Brightness.dark ? Palette.highContrastDark : Palette.highContrastLight)
      : !seuil ? (brightness == Brightness.dark ? Palette.dark : Palette.light)
      : brightness == Brightness.dark ? Palette.heure
      : (calmDay ?? simplified) ? Palette.calme : Palette.horizon;
  final scheme = ColorScheme(
    brightness: brightness,
    primary: p.primary,
    onPrimary: p.onPrimary,
    secondary: p.accent,
    onSecondary: p.onPrimary,
    error: p.danger,
    onError: brightness == Brightness.dark ? Colors.black : Colors.white,
    surface: p.surface,
    onSurface: p.onSurface,
    onSurfaceVariant: p.muted,
    outline: p.outline,
    surfaceContainerHighest: p.surfaceHigh,
    surfaceContainerHigh: p.surfaceHigh,
    surfaceContainer: p.surfaceHigh,
  );
  final base = ThemeData(useMaterial3: true, colorScheme: scheme, brightness: brightness, fontFamily: seuil ? 'AtkinsonHyperlegible' : 'PlusJakartaSans');
  var text = base.textTheme.apply(bodyColor: p.onSurface, displayColor: p.onSurface).copyWith(
        displaySmall: base.textTheme.displaySmall?.copyWith(fontWeight: FontWeight.w800, letterSpacing: -1, color: p.onSurface),
        headlineMedium: base.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w800, letterSpacing: -0.6, color: p.onSurface),
        headlineSmall: base.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -0.4, color: p.onSurface),
        titleLarge: base.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700, color: p.onSurface),
        titleMedium: base.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600, color: p.onSurface),
        bodyLarge: base.textTheme.bodyLarge?.copyWith(height: 1.45, color: p.onSurface),
        bodyMedium: base.textTheme.bodyMedium?.copyWith(height: 1.45, color: p.onSurface),
        bodySmall: base.textTheme.bodySmall?.copyWith(color: p.muted),
      );
  if (seuil) {
    TextStyle? heading(TextStyle? style) => style?.copyWith(
      fontFamily: 'Sora',
      fontVariations: const [ui.FontVariation('wght', 700)],
      height: 1.24,
    );
    text = text.copyWith(
      displaySmall: heading(text.displaySmall),
      headlineLarge: heading(text.headlineLarge),
      headlineMedium: heading(text.headlineMedium),
      headlineSmall: heading(text.headlineSmall),
      titleLarge: heading(text.titleLarge),
      bodyMedium: text.bodyMedium?.copyWith(fontSize: simplified ? 18 : 16),
      bodySmall: text.bodySmall?.copyWith(fontSize: 14),
    );
  }
  final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.button));
  final focusSide = BorderSide(color: p.focus, width: 3);
  return base.copyWith(
    scaffoldBackgroundColor: p.background,
    textTheme: text,
    focusColor: p.focus.withValues(alpha: 0.24),
    visualDensity: VisualDensity.standard,
    materialTapTargetSize: MaterialTapTargetSize.padded,
    pageTransitionsTheme: reduceMotion
        ? PageTransitionsTheme(builders: {for (final t in TargetPlatform.values) t: const _NoTransition()})
        : base.pageTransitionsTheme,
    appBarTheme: AppBarTheme(
      backgroundColor: p.background,
      foregroundColor: p.onSurface,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      toolbarHeight: iconTapFor(minTap) > kToolbarHeight ? iconTapFor(minTap) : null,
      // Taille écrite ici : à ce stade le thème ne la connaît pas encore, et le titre retombait à 14.
      titleTextStyle: text.titleLarge?.copyWith(fontSize: 20),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: ButtonStyle(
        minimumSize: WidgetStatePropertyAll(Size(minTap, primaryTap)),
        shape: WidgetStatePropertyAll(shape),
        textStyle: WidgetStatePropertyAll(text.titleMedium?.copyWith(fontSize: 16)),
        side: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.focused) ? focusSide : null),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: ButtonStyle(
        minimumSize: WidgetStatePropertyAll(Size(minTap, primaryTap)),
        shape: WidgetStatePropertyAll(shape),
        textStyle: WidgetStatePropertyAll(text.titleMedium?.copyWith(fontSize: 16)),
        foregroundColor: WidgetStatePropertyAll(p.onSurface),
        side: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.focused) ? focusSide : BorderSide(color: p.outline)),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: ButtonStyle(
        minimumSize: WidgetStatePropertyAll(Size(minTap, minTap)),
        foregroundColor: WidgetStatePropertyAll(p.primary),
        side: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.focused) ? focusSide : null),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: ButtonStyle(minimumSize: WidgetStatePropertyAll(Size.square(iconTapFor(minTap)))),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: p.surfaceHigh,
      contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 18),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(Radii.button), borderSide: BorderSide(color: p.outline)),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(Radii.button), borderSide: BorderSide(color: p.outline)),
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(Radii.button), borderSide: focusSide),
      labelStyle: TextStyle(color: p.muted),
      hintStyle: TextStyle(color: p.muted),
      // Aide et erreur entières, même en texte agrandi : par défaut elles étaient abrégées sur une ligne.
      // Texte agrandi : le nom du champ reste au-dessus, en entier, au lieu d'être abrégé dans le champ.
      floatingLabelBehavior: largeText ? FloatingLabelBehavior.always : FloatingLabelBehavior.auto,
      helperMaxLines: 6,
      errorMaxLines: 6,
    ),
    // Un appui un peu long (plus d'une demi-seconde) ouvrait l'info-bulle et l'action ne partait pas.
    // Le nom du bouton reste lu par TalkBack et s'affiche toujours au survol d'une souris.
    tooltipTheme: const TooltipThemeData(triggerMode: TooltipTriggerMode.manual),
    // Piste discrète : par défaut elle prenait la couleur lagon, aussi forte que la progression.
    progressIndicatorTheme: ProgressIndicatorThemeData(color: p.primary, linearTrackColor: p.primary.withValues(alpha: 0.18)),
    chipTheme: base.chipTheme.copyWith(
      backgroundColor: p.surfaceHigh,
      selectedColor: p.primary,
      // Police reprise du thème : un style nu faisait retomber les puces dans la police du système.
      labelStyle: text.labelLarge?.copyWith(fontSize: 14, color: p.onSurface),
      secondaryLabelStyle: text.labelLarge?.copyWith(fontSize: 14, color: p.onPrimary),
      checkmarkColor: p.onPrimary,
      // Moins de contours : puces sur fond tonal ; contour net seulement en contraste élevé.
      side: highContrast ? BorderSide(color: p.outline) : BorderSide.none,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.chip)),
      padding: EdgeInsets.symmetric(horizontal: 10, vertical: minTap > kMinTap ? (minTap - 14) / 2 : 10),
    ),
    tabBarTheme: TabBarThemeData(
      dividerColor: p.outline.withValues(alpha: highContrast ? 1 : 0.22),
      labelStyle: text.titleSmall?.copyWith(fontSize: 15, fontWeight: FontWeight.w700),
      unselectedLabelStyle: text.titleSmall?.copyWith(fontSize: 15, fontWeight: FontWeight.w500),
    ),
    // Mode autonomie : lignes de liste au moins aussi hautes que la zone tactile choisie.
    listTileTheme: ListTileThemeData(minTileHeight: minTap > kMinTap ? minTap : null),
    navigationBarTheme: NavigationBarThemeData(
      height: (seuil && largeText ? 96.0 : 76.0) + (minTap - kMinTap),
      backgroundColor: p.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      indicatorColor: p.primary.withValues(alpha: brightness == Brightness.dark ? 0.28 : 0.14),
      indicatorShape: const StadiumBorder(),
      labelTextStyle: WidgetStatePropertyAll(TextStyle(fontFamily: seuil ? 'AtkinsonHyperlegible' : null, color: p.onSurface, fontWeight: FontWeight.w600, fontSize: seuil ? 14 : 12)),
      iconTheme: WidgetStateProperty.resolveWith((s) => IconThemeData(color: s.contains(WidgetState.selected) ? p.primary : p.muted)),
    ),
    snackBarTheme: SnackBarThemeData(behavior: SnackBarBehavior.floating, backgroundColor: p.onSurface, contentTextStyle: text.bodyMedium?.copyWith(fontSize: 15, color: p.surface)),
    dividerTheme: DividerThemeData(color: p.outline.withValues(alpha: highContrast ? 1 : 0.22), space: 1),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: p.surface,
      surfaceTintColor: Colors.transparent,
      showDragHandle: true,
      dragHandleColor: p.outline,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(Radii.sheet))),
    ),
    dialogTheme: DialogThemeData(backgroundColor: p.surface, surfaceTintColor: Colors.transparent, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.card))),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        minimumSize: WidgetStatePropertyAll(Size(minTap, minTap)),
        // Le composant ignore la hauteur minimale : c'est la marge intérieure qui l'agrandit en mode autonomie.
        padding: minTap > kMinTap ? WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 12, vertical: (minTap - 14) / 2)) : null,
        side: WidgetStatePropertyAll(BorderSide(color: highContrast ? p.outline : p.outline.withValues(alpha: 0.6))),
        backgroundColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? p.primary.withValues(alpha: brightness == Brightness.dark ? 0.28 : 0.14) : p.surface),
        foregroundColor: WidgetStatePropertyAll(p.onSurface),
        textStyle: WidgetStateProperty.resolveWith((s) => text.labelLarge?.copyWith(fontSize: 14, fontWeight: s.contains(WidgetState.selected) ? FontWeight.w700 : FontWeight.w500)),
      ),
    ),
    checkboxTheme: CheckboxThemeData(
      fillColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? p.primary : Colors.transparent),
      checkColor: WidgetStatePropertyAll(p.onPrimary),
      side: BorderSide(color: p.outline, width: 2),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
    ),
    extensions: [UnlimitedTheme(palette: p, glass: !highContrast && !(seuil && simplified), reduceMotion: reduceMotion, brightness: brightness, minTap: minTap, hand: hand, simplified: simplified)],
  );
}

class _NoTransition extends PageTransitionsBuilder {
  const _NoTransition();
  // Durée nulle aussi : sinon l'écran attendait 300 ms sans rien montrer.
  @override
  Duration get transitionDuration => Duration.zero;
  @override
  Duration get reverseTransitionDuration => Duration.zero;
  @override
  Widget buildTransitions<T>(PageRoute<T> route, BuildContext context, Animation<double> a, Animation<double> b, Widget child) => child;
}
