import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unlimited/core/settings/app_settings.dart';
import 'a11y_audit.dart' as a11y;
import 'helpers.dart';
import 'wave3_test.dart' show Wave3Repository;
import 'wave4_accessibility_test.dart' show crowdedTogether;

/// Audit systématique (docs/AUDIT_ACCESSIBILITE_V8.md) : chaque écran principal, une seule ouverture,
/// puis 4 tailles × 100 % et 200 % × clair, sombre, contraste élevé, et un tour complet au clavier.
/// Pour ajouter un écran : une ligne dans [_screens].
const _sizes = [Size(320, 568), Size(360, 640), Size(412, 915), Size(800, 1280)];
const _themes = {
  'clair': (theme: 'light', contrast: false),
  'sombre': (theme: 'dark', contrast: false),
  'contraste': (theme: 'light', contrast: true),
};

final _screens = <String, FakeRepository Function()>{
  for (final r in [
    '/home', '/explore', '/events', '/events/e1', '/places/x', '/places/real', '/planner', '/plans/p', '/favorites', '/calendar',
    '/life/routines', '/life/helpers', '/life/settings', '/life/share', '/profile', '/profile/needs', '/profile/display', '/profile/privacy',
    '/profile/mobility', '/profile/sessions', '/profile/consents', '/profile/region', '/pass', '/pass/edit', '/pass/share',
  ]) r: FakeRepository.new,
  for (final r in ['/assistant', '/assistant/briefing', '/assistant/settings', '/admin', '/admin/cases/c', '/profile/autonomy']) r: Wave3Repository.new,
  for (final r in [
    '/together', '/together/edit', '/together/discover', '/together/rules', '/together/sanctions', '/together/sanctions/s1/appeal', '/together/groups',
    '/together/groups/new', '/together/groups/g1', '/together/groups/g1?section=polls', '/together/groups/g1?section=members', '/together/groups/g1/outing',
    '/together/groups/g1/outings/o1', '/together/groups/g1/poll', '/together/groups/g1/sharing', '/together/thread/c1', '/together/notifications', '/moderation',
  ]) r: crowdedTogether,
};

/// Défauts connus hors du domaine « design » de la vague 8, signalés dans docs/AUDIT_ACCESSIBILITE_V8.md.
/// Un défaut absent de cette liste fait échouer le test ; une ligne corrigée est à retirer ici.
const _known = <String, List<String>>{};

Future<void> _set(WidgetTester tester, Harness h, Size size, double scale, String theme) async {
  tester.view.physicalSize = size * 2;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  final t = _themes[theme]!;
  final c = h.container.read(settingsProvider.notifier), s = h.container.read(settingsProvider);
  if (s.theme != t.theme || s.highContrast != t.contrast) await c.update(s.copyWith(theme: t.theme, highContrast: t.contrast));
  await tester.pumpAndSettle();
}

/// Erreurs d'affichage depuis le dernier appel, avec la ligne de code en cause.
final _raised = <String>[];
List<String> _errors() {
  final out = [..._raised];
  _raised.clear();
  return out;
}

void _record(FlutterErrorDetails d) {
  final at = RegExp(r'mobile/(lib/[^\s)]+)').firstMatch(d.toDiagnosticsNode().toStringDeep())?[1] ?? '';
  _raised.add('$at ${d.exceptionAsString().split('\n').first}');
}

/// Textes abrégés par des points de suspension : illisibles pour qui agrandit les caractères.
Set<String> _cut(WidgetTester tester) => {
      for (final e in find.byType(RichText).evaluate())
        if (e.renderObject case final RenderParagraph r when r.hasSize && r.overflow == TextOverflow.ellipsis && (r.didExceedMaxLines || !r.softWrap && r.getMaxIntrinsicWidth(double.infinity) > r.size.width + 0.5))
          r.text.toPlainText(),
    };

/// Une ligne coupée par le bord d'une liste n'est pas une petite cible : elle est mesurée au défilement suivant.
bool _clipped(WidgetTester tester, Rect r) => find.byType(Scrollable).evaluate().any((e) {
      final box = e.renderObject! as RenderBox;
      final v = box.localToGlobal(Offset.zero) & box.size;
      return v.overlaps(r.inflate(1)) && ((r.top - v.top).abs() < 1 || (r.bottom - v.bottom).abs() < 1 || (r.left - v.left).abs() < 1 || (r.right - v.right).abs() < 1);
    });

Future<List<String>> _guidelines(WidgetTester tester, {bool targets = true}) async => [
      if (targets)
        for (final a in a11y.visibleActions(tester)) ...[
          if (a.name.isEmpty) 'sans nom',
          if ((a.rect.width < 47.9 || a.rect.height < 47.9) && !_clipped(tester, a.rect)) 'cible ${a.rect.width.round()}×${a.rect.height.round()} [${a.rect.top.round()}] : ${a.name}',
        ],
      if (await textContrastGuideline.evaluate(tester) case final r when !r.passed) 'contraste : ${r.reason}',
    ];

ScrollableState? _page(WidgetTester tester) => find
    .byType(Scrollable)
    .hitTestable()
    .evaluate()
    .map((e) => (e as StatefulElement).state as ScrollableState)
    .where((s) => s.position.axis == Axis.vertical && s.context.findAncestorWidgetOfExactType<EditableText>() == null && s.position.maxScrollExtent > 0)
    .firstOrNull;

/// Rend chaque partie de la page à l'écran, de haut en bas, puis revient en haut.
Future<void> _scroll(WidgetTester tester, Future<void> Function() at) async {
  await at();
  final page = _page(tester);
  if (page == null) return;
  for (var i = 0; i < 40 && page.mounted && page.position.pixels < page.position.maxScrollExtent; i++) {
    page.position.jumpTo((page.position.pixels + page.position.viewportDimension * 0.8).clamp(0, page.position.maxScrollExtent));
    await tester.pumpAndSettle();
    await at();
  }
  if (page.mounted) page.position.jumpTo(0);
  await tester.pumpAndSettle();
}

String _focused() => FocusManager.instance.primaryFocus?.context?.findRenderObject()?.hashCode.toString() ?? '';

Rect? _focusRect() {
  final r = FocusManager.instance.primaryFocus?.context?.findRenderObject();
  return r is RenderBox && r.hasSize ? r.localToGlobal(Offset.zero) & r.size : null;
}

/// Tour complet au clavier : tout ce qui se touche à l'ouverture reçoit le focus, à l'écran, et le tour se referme.
Future<List<String>> _keyboard(WidgetTester tester, String route) async {
  final out = <String>[];
  final radios = {
    for (final n in find.semantics.byPredicate((n) => n.getSemanticsData().flagsCollection.isInMutuallyExclusiveGroup).evaluate()) n.getSemanticsData().label.replaceAll('\n', ' '),
  };
  final toReach = {for (final a in a11y.visibleActions(tester)) if (!radios.contains(a.name)) a.name};
  final screen = Offset.zero & (tester.view.physicalSize / tester.view.devicePixelRatio);
  final seen = <FocusNode>{};
  var closed = false;
  for (var i = 0; i < 260; i++) {
    final before = _focused();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    final node = FocusManager.instance.primaryFocus!;
    if (!seen.add(node)) {
      closed = true;
      if (_focused() == before && seen.length > 1) out.add('impasse au clavier après ${seen.length} éléments');
      break;
    }
    final rect = _focusRect();
    if (rect == null || !rect.overlaps(screen)) out.add('focus hors de l’écran : ${node.debugLabel ?? node.context?.widget}');
    for (final n in find.semantics.byPredicate((n) => n.getSemanticsData().flagsCollection.isFocused.toString().endsWith('isTrue')).evaluate()) {
      final d = n.getSemanticsData();
      final name = [d.label, d.value, d.tooltip].where((s) => s.isNotEmpty).join(' | ').replaceAll('\n', ' ');
      // Un champ actif annonce aussi son exemple ; un groupe à choix unique est un seul arrêt (puis les flèches).
      toReach.removeWhere((r) => r == name || d.flagsCollection.isTextField && name.startsWith(r));
    }
  }
  if (!closed) out.add('le tour du clavier ne se referme pas');
  for (final n in toReach) {
    out.add('jamais atteint au clavier : $n');
  }
  return out;
}

void main() {
  for (final MapEntry(key: route, value: repo) in _screens.entries) {
    testWidgets('audit : $route', (tester) async {
      final handle = tester.ensureSemantics();
      final h = await pumpApp(tester, location: route, repoOverride: repo());
      expect(find.text('Page introuvable'), findsNothing);
      final found = <String>{};
      final onError = FlutterError.onError;
      FlutterError.onError = _record;
      addTearDown(() => FlutterError.onError = onError);
      final cut = <String>{};
      for (final size in _sizes) {
        for (final scale in [1.0, 2.0]) {
          for (final theme in _themes.keys) {
            await _set(tester, h, size, scale, theme);
            final where = '${size.width.round()}×${size.height.round()} ${(scale * 100).round()} % $theme';
            found.addAll(_errors().map((e) => '$where : $e'));
            // Toute la page, aux deux extrêmes ; ailleurs, l'ouverture suffit à révéler un débordement.
            if (size == _sizes.first && scale == 2 || size == _sizes[2] && scale == 1) {
              await _scroll(tester, () async {
                found.addAll((await _guidelines(tester, targets: theme == 'clair')).map((e) => '$where : $e'));
                found.addAll(_errors().map((e) => '$where : $e'));
                if (theme == 'clair') cut.addAll(_cut(tester));
              });
            }
          }
        }
      }
      await _set(tester, h, _sizes[2], 1, 'clair');
      found.addAll(await _keyboard(tester, route));
      FlutterError.onError = onError;
      final news = [...found, ...cut.map((c) => 'coupé : $c')]..removeWhere((f) => (_known[route] ?? const []).any(f.contains));
      expect(news, isEmpty, reason: news.map((f) => '@@ $f').join('\n'));
      handle.dispose();
    });
  }
}
