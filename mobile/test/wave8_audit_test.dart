import 'dart:math';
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
/// Pour ajouter un écran : une ligne dans [screens].
const auditSizes = [Size(320, 568), Size(360, 640), Size(412, 915), Size(800, 1280)];
const auditThemes = {
  'clair': (theme: 'light', contrast: false),
  'sombre': (theme: 'dark', contrast: false),
  'contraste': (theme: 'light', contrast: true),
};

final screens = <String, FakeRepository Function()>{
  for (final r in [
    '/home', '/explore', '/events', '/events/e1', '/places/x', '/places/real', '/planner', '/plans/p', '/plans/p/questions', '/plans/p/edit', '/plans/p/bilan', '/plans/p/refaire', '/bilans', '/modeles', '/places/x/signaler?nom=Mus%C3%A9e', '/ideas?window=now', '/ideas?window=weekend', '/ideas/time?minutes=120', '/say', '/say/show?id=door', '/say/manage', '/say/reach', '/admin/cases/next', '/admin/cases/sent', '/admin/cases/next/deposit', '/admin/cases/next/export', '/admin/pieces', '/admin/pieces/add', '/admin/pieces/card', '/equipment', '/equipment/item', '/equipment/item?id=large', '/equipment/use?id=large', '/equipment/kit?type=evening', '/equipment/outings/p1', '/equipment/breakdown', '/accesses/x', '/accesses/x/door', '/accesses/x/door?id=A', '/accesses/x/path?door=D&end=s&way=back', '/requests', '/requests/new', '/requests/r', '/requests/r/reply', '/homes', '/homes/new', '/homes/search', '/homes/home', '/homes/blocked', '/homes/good', '/homes/home/edit', '/homes/home/visit', '/rooms', '/rooms?placeId=x&name=H%C3%B4tel', '/rooms?tripId=t&itemId=h&name=H%C3%B4tel', '/rooms/l', '/trips', '/trips/new', '/trips/t', '/trips/t/settings', '/trips/t/item?kind=leg', '/trips/t/item?kind=stay', '/trips/t/item?kind=assist', '/trips/t/dossier', '/trips/t/share', '/trips/t/late/h', '/ideas/settings', '/ideas/dismissed', '/outing-check?planId=p', '/outing-check?placeId=x', '/favorites', '/calendar',
    '/life/routines', '/life/helpers', '/life/settings', '/life/share', '/life/help', '/life/help/new', '/life/help/weekly', '/life/help/single', '/help/ask', '/profile', '/profile/needs', '/profile/display', '/profile/privacy',
    '/profile/mobility', '/profile/sessions', '/profile/consents', '/profile/region', '/pass', '/pass/edit', '/pass/share',
  ]) r: FakeRepository.new,
  for (final r in ['/outing', '/outing/problem', '/outing/problem?now=1']) r: () => FakeRepository()..startOutingJson('p'),
  '/plans/p/edit?apercu=1': () => FakeRepository()..editScenario = 'chain',
  '/plans/p/edit?question=1': () => FakeRepository()..editScenario = 'choice',
  for (final r in ['/assistant?planId=p', '/assistant', '/assistant/briefing', '/assistant/settings', '/admin', '/admin/cases/c', '/profile/autonomy']) r: Wave3Repository.new,
  for (final r in [
    '/together', '/together/edit', '/together/discover', '/together/rules', '/together/sanctions', '/together/sanctions/s1/appeal', '/together/groups',
    '/together/groups/new', '/together/groups/g1', '/together/groups/g1?section=polls', '/together/groups/g1?section=members', '/together/groups/g1/outing', '/together/groups/g1/meet', '/together/groups/g1/meets/m1', '/together/groups/g1/consult', '/together/groups/g1/consults/c1', '/together/groups/g1/consults/c1/libre', '/together/groups/g1/links', '/together/join', '/together/meet',
    '/together/groups/g1/outings/o1', '/profile/widget', '/together/groups/g1/outings/o1/costs', '/together/groups/g1/outings/o1/costs/new', '/together/groups/g1/outings/o1/costs/depense', '/together/groups/g1/outings/o1/costs/depense/edit', '/together/groups/g1/poll', '/together/groups/g1/sharing', '/together/thread/c1', '/together/notifications', '/moderation',
  ]) r: crowdedTogether,
};

/// Défauts connus hors du domaine « design » de la vague 8, signalés dans docs/AUDIT_ACCESSIBILITE_V8.md.
/// Un défaut absent de cette liste fait échouer le test ; une ligne corrigée est à retirer ici.
const _known = <String, List<String>>{
  // Accueil : le nom du champ disparaît quand il reçoit le focus (seul l'exemple reste annoncé), et il est abrégé.
  '/home': ['Votre envie'],
  '/profile/needs': ['Largeur de porte minimale', 'Temps de préparation avant', 'Précisions (facultatif)'],
  '/profile/display': ['Affichage et accessibilité'],
  '/profile/privacy': ['Confidentialité et données'],
  '/pass/edit': ['Prénom affiché', 'Précision', 'Langues (séparées'],
  '/together/discover': ['Rechercher un pseudo'],
  '/together/sanctions/s1/appeal': ['Quelques mots suffisent'],
  '/together/groups/g1/sharing': ['Ex. Un endroit calme', 'Me joindre autrement'],
  '/together/notifications': ['Notifications Together'],
};

Future<void> setView(WidgetTester tester, Harness h, Size size, double scale, String theme) async {
  tester.view.physicalSize = size * 2;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  final t = auditThemes[theme]!;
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

bool _isHint(Element e) {
  final text = (e.widget as RichText).text.toPlainText();
  final field = e.findAncestorWidgetOfExactType<InputDecorator>();
  final d = field?.decoration;
  return d != null && ![d.labelText, d.helperText, d.errorText, d.counterText].contains(text);
}

/// Textes abrégés par des points de suspension : illisibles pour qui agrandit les caractères.
Set<String> _cut(WidgetTester tester) => {
      // Un exemple invisible (champ rempli) ou abrégé ne prive de rien : le nom et l'aide du champ sont entiers.
      for (final e in find.byType(RichText).evaluate())
        if (!_isHint(e))
          if (e.renderObject case final RenderParagraph r when r.hasSize && r.overflow == TextOverflow.ellipsis && (r.didExceedMaxLines || !r.softWrap && r.getMaxIntrinsicWidth(double.infinity) > r.size.width + 0.5))
          r.text.toPlainText(),
    };

ScrollableState? _page(WidgetTester tester) => find
    .byType(Scrollable)
    .hitTestable()
    .evaluate()
    .map((e) => (e as StatefulElement).state as ScrollableState)
    .where((s) => s.position.axis == Axis.vertical && s.context.findAncestorWidgetOfExactType<EditableText>() == null && s.position.maxScrollExtent > 0)
    .firstOrNull;

/// Rend chaque partie de la page à l'écran, de haut en bas, puis revient en haut.
Future<void> scrollPage(WidgetTester tester, Future<void> Function() at) async {
  await at();
  final page = _page(tester);
  if (page == null) return;
  for (var i = 0; i < 300 && page.mounted && page.position.pixels < page.position.maxScrollExtent; i++) {
    page.position.jumpTo((page.position.pixels + page.position.viewportDimension * 0.4).clamp(0, page.position.maxScrollExtent));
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
      toReach.removeWhere((r) => r == name || d.flagsCollection.isTextField && (name.contains(r) || r.contains(name)));
    }
  }
  if (!closed) out.add('le tour du clavier ne se referme pas');
  for (final n in toReach) {
    out.add('jamais atteint au clavier : $n');
  }
  return out;
}

/// Vraie police de l'application : celle des tests, deux fois trop large, invente des textes coupés.
Future<void> _realFont() async {
  final font = FontLoader('PlusJakartaSans');
  for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold', 'ExtraBold']) {
    font.addFont(rootBundle.load('assets/fonts/PlusJakartaSans-$w.ttf'));
  }
  await font.load();
}

void main() {
  setUpAll(_realFont);
  for (final MapEntry(key: route, value: repo) in screens.entries) {
    testWidgets('audit : $route', (tester) async {
      final handle = tester.ensureSemantics();
      final h = await pumpApp(tester, location: route, repoOverride: repo());
      expect(find.text('Page introuvable'), findsNothing);
      final found = <String>{};
      final onError = FlutterError.onError;
      FlutterError.onError = _record;
      addTearDown(() => FlutterError.onError = onError);
      final cut = <String>{};
      for (final size in auditSizes) {
        for (final scale in [1.0, 2.0]) {
          for (final theme in auditThemes.keys) {
            await setView(tester, h, size, scale, theme);
            final where = '${size.width.round()}×${size.height.round()} ${(scale * 100).round()} % $theme';
            found.addAll(_errors().map((e) => '$where : $e'));
            // Toute la page, aux deux extrêmes ; ailleurs, l'ouverture suffit à révéler un débordement.
            if (size == auditSizes.first && scale == 2 || size == auditSizes[2] && scale == 1) {
              // Une ligne coupée par le bord de la liste est mesurée entière à un autre moment du défilement : on garde la plus grande taille vue.
              final best = <String, Size>{};
              await scrollPage(tester, () async {
                found.addAll(_errors().map((e) => '$where : $e'));
                if (theme != 'clair') return;
                cut.addAll(_cut(tester));
                await a11y.freshSemantics(tester);
                for (final a in a11y.visibleActions(tester)) {
                  if (a.name.isEmpty) found.add('$where : sans nom');
                  final b = best[a.name] ?? Size.zero;
                  best[a.name] = Size(max(a.rect.width, b.width), max(a.rect.height, b.height));
                }
              });
              for (final MapEntry(:key, :value) in best.entries) {
                // À moitié sortie, une ligne n'annonce que le début de son nom : on la retrouve entière sous son nom complet.
                final whole = best.entries.any((o) => o.key.contains(key) && o.value.width >= 47.9 && o.value.height >= 47.9);
                if (!whole) found.add('$where : cible ${value.width.round()}×${value.height.round()} : $key');
              }
            }
          }
        }
      }
      await setView(tester, h, auditSizes[2], 1, 'clair');
      found.addAll(await _keyboard(tester, route));
      FlutterError.onError = onError;
      final news = [...found, ...cut.map((c) => 'coupé : $c')]..removeWhere((f) => (_known[route] ?? const []).any(f.contains));
      expect(news, isEmpty, reason: news.map((f) => '@@ $f').join('\n'));
      handle.dispose();
    });
  }
}
