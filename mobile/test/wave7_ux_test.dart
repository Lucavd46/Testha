import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unlimited/core/api/api_client.dart';
import 'package:unlimited/core/api/models.dart';
import 'package:unlimited/core/api/life_models.dart';
import 'package:unlimited/design/theme.dart';
import 'package:unlimited/design/widgets/common.dart';
import 'package:unlimited/design/widgets/focus_ring.dart';
import 'package:unlimited/features/life/life_screen.dart' show LifeView;
import 'helpers.dart';

/// Vague 7 : corrections de l'audit d'expérience utilisateur (docs/AUDIT_UX_V7.md).
class _Repo extends FakeRepository {
  bool failChat = false, failRevoke = false;

  @override
  Future<({String conversationId, ChatMessage reply, String engine, bool localOnly})> sendMessage(String message, {String? conversationId, String? planId}) async {
    if (failChat) {
      calls.add('chat-échec:$message');
      throw ApiException(null, 'offline', 'Impossible de joindre le serveur.');
    }
    return super.sendMessage(message, conversationId: conversationId);
  }

  @override
  Future<void> revokePassShare(String id) async {
    if (failRevoke) throw ApiException(null, 'offline', 'Impossible de joindre le serveur.');
    return super.revokePassShare(id);
  }

  @override
  Future<List<ConversationInfo>> conversations() async => [
        ConversationInfo.fromJson({'id': 'c1', 'title': 'Concert à Nancy', 'updatedAt': '2026-12-20T10:00:00Z'}),
        ConversationInfo.fromJson({'id': 'c2', 'title': 'Mon dossier', 'updatedAt': '2026-12-21T10:00:00Z'}),
      ];
  @override
  Future<void> deleteConversation(String id) async => calls.add('deleteConversation:$id');
  @override
  Future<void> deleteRoutine(String id, {bool confirmPrescribed = false}) async => calls.add('deleteRoutine:$id');
  @override
  Future<void> deleteHelper(String id) async {
    calls.add('deleteHelper:$id');
    throw ApiException(null, 'offline', 'Impossible de joindre le serveur.');
  }
}

Future<void> _tap(WidgetTester tester, Finder f) async {
  if (f.evaluate().isEmpty) await tester.scrollUntilVisible(f, 200, scrollable: find.byType(Scrollable).first);
  await tester.ensureVisible(f);
  await tester.pumpAndSettle();
  await tester.tap(f);
  await tester.pumpAndSettle();
}

/// Bouton retour du téléphone.
Future<void> _back(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
}

Rect? _ring(WidgetTester tester) => (tester.widget<CustomPaint>(find.byKey(const Key('focus-ring'))).painter! as FocusRingPainter).rect.value;

void main() {
  test('accord en nombre : zéro et un au singulier', () {
    expect([0, 1, 2].map((n) => plural(n, 'besoin non satisfait', 'besoins non satisfaits')), ['0 besoin non satisfait', '1 besoin non satisfait', '2 besoins non satisfaits']);
    expect(plural(3, 'routine'), '3 routines');
  });

  group('lecture', () {
    for (final id in ['demo', 'real']) {
      testWidgets('fiche ($id) : le titre est lu seul, la provenance à part', (tester) async {
        final handle = tester.ensureSemantics();
        await pumpApp(tester, location: '/places/$id');
        final name = PlaceDetail.fromJson(fixture(id == 'real' ? 'place_detail_real' : 'place_detail')).summary.name;
        final title = tester.getSemantics(find.text(name).first);
        expect(title.label, name);
        expect(title.flagsCollection.isHeader, isTrue);
        final badge = tester.getSemantics(find.byType(id == 'real' ? Icon : DemoBadge).first);
        if (id == 'demo') expect(badge.label, 'Donnée de démonstration, fictive');
        handle.dispose();
      });
    }

    testWidgets('titres d’écran et boutons plus grands que le texte courant', (tester) async {
      await pumpApp(tester, location: '/profile');
      double size(Finder f) => tester.renderObject<RenderParagraph>(find.descendant(of: f, matching: find.byType(RichText)).first).text.style!.fontSize!;
      expect(size(find.descendant(of: find.byType(AppBar), matching: find.text('Profil'))), 20);
      expect(tester.widget<AppBar>(find.byType(AppBar)).title, isNotNull);
    });

    testWidgets('les puces gardent la police de l’application', (tester) async {
      await pumpApp(tester, location: '/profile/needs');
      final p = tester.renderObject<RenderParagraph>(find.descendant(of: find.widgetWithText(FilterChip, 'Scooter'), matching: find.byType(RichText)).first);
      expect(p.text.style!.fontFamily, contains('PlusJakartaSans'));
    });

    testWidgets('360 dp : « Semaine » tient sur une ligne ; à 200 %, des puces entières', (tester) async {
      await pumpApp(tester, location: '/calendar', size: const Size(360, 640));
      RenderParagraph p() => tester.renderObject<RenderParagraph>(find.descendant(of: find.text('Semaine'), matching: find.byType(RichText)));
      int lines() => p().getBoxesForSelection(const TextSelection(baseOffset: 0, extentOffset: 7)).map((b) => b.top).toSet().length;
      expect(lines(), 1);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      await tester.pumpAndSettle();
      expect(find.widgetWithText(ChoiceChip, 'Semaine'), findsOneWidget);
      expect(lines(), 1);
      expect(tester.takeException(), isNull);
    });
  });

  group('atteindre', () {
    testWidgets('l’anneau de focus suit le clavier et disparaît au toucher', (tester) async {
      FocusManager.instance.highlightStrategy = FocusHighlightStrategy.automatic;
      await pumpApp(tester, location: '/profile/privacy');
      expect(_ring(tester), isNull);
      final button = find.widgetWithText(OutlinedButton, 'Effacer mes besoins, soins et démarches');
      for (var i = 0; i < 10 && _ring(tester) != tester.getRect(button); i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
      }
      expect(_ring(tester), tester.getRect(button));
      await tester.tapAt(const Offset(200, 860));
      await tester.pumpAndSettle();
      expect(_ring(tester), isNull);
    });

    testWidgets('mode autonomie : boutons icônes et puces grandissent aussi', (tester) async {
      await pumpApp(tester, location: '/assistant', prefs: {'autonomy': true, 'touchSize': 80}, size: const Size(360, 740));
      expect(tester.getSize(find.byTooltip('Réglages du Copilot')).shortestSide, greaterThanOrEqualTo(64));
      expect(tester.getSize(find.byTooltip('Envoyer')).shortestSide, greaterThanOrEqualTo(64));
      expect(tester.getSize(find.ancestor(of: find.text('Trouve-moi un restaurant accessible'), matching: find.byType(InkWell)).first).height, greaterThanOrEqualTo(80));
      expect(tester.takeException(), isNull);
    });

    testWidgets('mode autonomie : segments et filtres défilants à la taille choisie', (tester) async {
      final h = await pumpApp(tester, location: '/calendar', prefs: {'autonomy': true, 'touchSize': 80});
      expect(tester.getSize(find.byType(SegmentedButton<LifeView>)).height, greaterThanOrEqualTo(80));
      h.router.go('/explore');
      await tester.pumpAndSettle();
      await _tap(tester, find.byKey(const Key('filters')));
      expect(tester.getSize(find.widgetWithText(ChoiceChip, 'Restaurant')).height, greaterThanOrEqualTo(76));
      expect(tester.takeException(), isNull);
    });

    testWidgets('accueil : la flèche « Créer le plan » se voit sur son bouton', (tester) async {
      await pumpApp(tester);
      final c = tester.element(find.byTooltip('Créer le plan')).palette;
      expect(tester.widget<Icon>(find.descendant(of: find.byTooltip('Créer le plan'), matching: find.byType(Icon))).color, c.onPrimary);
    });

    for (final prefs in [const <String, Object>{}, const <String, Object>{'autonomy': true, 'touchSize': 80}]) {
      testWidgets('nouvelles mises en page sans débordement (${prefs.isEmpty ? 'normal' : 'autonomie 80 dp'})', (tester) async {
        for (final scale in [1.0, 2.0]) {
          final h = await pumpApp(tester, prefs: prefs, textScale: scale, size: const Size(320, 640));
          for (final l in ['/home', '/explore', '/calendar', '/profile', '/assistant', '/profile/autonomy', '/profile/mobility', '/life/settings', '/pass/edit', '/onboarding', '/nulle-part']) {
            h.router.go(l);
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull, reason: '$l à $scale');
          }
        }
      });
    }
  });

  group('ne rien perdre', () {
    testWidgets('besoins : quitter après un changement demande confirmation, sans changement non', (tester) async {
      final h = await pumpApp(tester, location: '/profile');
      h.router.push('/profile/needs');
      await tester.pumpAndSettle();
      await _back(tester);
      expect(find.text('Besoins et routines'), findsNothing, reason: 'rien de modifié : aucune question');

      h.router.push('/profile/needs');
      await tester.pumpAndSettle();
      await _tap(tester, find.text('Scooter'));
      await _back(tester);
      expect(find.text('Quitter sans enregistrer ?'), findsOneWidget);
      await _tap(tester, find.text('Continuer'));
      expect(find.text('Besoins et routines'), findsOneWidget);
      await _tap(tester, find.text('Enregistrer'));
      expect(find.text('Besoins et routines'), findsNothing, reason: 'enregistrer ferme sans question');
    });

    testWidgets('nouvel élément : le retour ne jette pas la saisie', (tester) async {
      await pumpApp(tester, location: '/calendar');
      await _tap(tester, find.text('Ajouter'));
      await tester.enterText(find.widgetWithText(TextField, 'Titre'), 'Dentiste');
      await _back(tester);
      expect(find.text('Quitter sans enregistrer ?'), findsOneWidget);
      await _tap(tester, find.text('Continuer'));
      expect(find.text('Dentiste'), findsOneWidget);
    });

    testWidgets('déplacements : après « Enregistrer », on quitte sans question', (tester) async {
      final h = await pumpApp(tester, location: '/profile');
      h.router.push('/profile/mobility');
      await tester.pumpAndSettle();
      await tester.drag(find.byKey(const Key('max-walk')), const Offset(120, 0));
      await tester.pumpAndSettle();
      await _tap(tester, find.byKey(const Key('save-mobility')));
      await _back(tester);
      expect(find.text('Quitter sans enregistrer ?'), findsNothing);
      expect(find.text('Mon profil'), findsOneWidget);
    });

    testWidgets('Copilot : message non envoyé, « Renvoyer » sans le retaper ni le doubler', (tester) async {
      final repo = _Repo()..failChat = true;
      await pumpApp(tester, location: '/assistant', repoOverride: repo);
      await tester.enterText(find.byType(TextField), 'Un restaurant demain');
      await tester.tap(find.byTooltip('Envoyer'));
      await tester.pumpAndSettle();
      expect(find.text('Renvoyer'), findsOneWidget);
      repo.failChat = false;
      await _tap(tester, find.text('Renvoyer'));
      expect(repo.calls, containsAllInOrder(['chat-échec:Un restaurant demain', 'chat:Un restaurant demain']));
      expect(find.text('Un restaurant demain'), findsOneWidget);
      expect(find.text('Renvoyer'), findsNothing);
    });

    testWidgets('bienvenue : le retour du téléphone revient à l’étape précédente', (tester) async {
      await pumpApp(tester, location: '/onboarding', repoOverride: FakeRepository()..needsConsent = false);
      await _tap(tester, find.text('Suivant'));
      expect(find.text('Étape 2 sur 4'), findsOneWidget);
      await _back(tester);
      expect(find.text('Étape 1 sur 4'), findsOneWidget);
    });
  });

  group('confirmer avant d’effacer', () {
    testWidgets('se déconnecter', (tester) async {
      await pumpApp(tester, location: '/profile');
      await _tap(tester, find.widgetWithText(OutlinedButton, 'Se déconnecter'));
      expect(find.text('Se déconnecter ?'), findsOneWidget);
      await _tap(tester, find.text('Rester'));
      expect(find.text('Mon profil'), findsNothing);
      expect(find.byType(NavigationBar), findsOneWidget);
      await _tap(tester, find.widgetWithText(OutlinedButton, 'Se déconnecter'));
      await _tap(tester, find.widgetWithText(FilledButton, 'Se déconnecter'));
      expect(find.text('Connexion'), findsOneWidget);
    });

    testWidgets('une routine', (tester) async {
      final repo = _Repo();
      await pumpApp(tester, location: '/life/routines', repoOverride: repo);
      final r = LifeRoutine.fromJson((fixture('routines')['items'] as List).first as Map<String, dynamic>);
      await _tap(tester, find.text(r.title));
      await _tap(tester, find.text('Supprimer la routine'));
      expect(find.text('Supprimer cette routine ?'), findsOneWidget);
      await _tap(tester, find.text('Annuler'));
      expect(repo.calls.where((c) => c.startsWith('deleteRoutine')), isEmpty);
      await _tap(tester, find.text('Supprimer la routine'));
      await _tap(tester, find.widgetWithText(FilledButton, 'Supprimer'));
      expect(repo.calls, contains('deleteRoutine:${r.id}'));
    });

    testWidgets('une aide : confirmation, puis échec réseau visible et fiche gardée', (tester) async {
      final repo = _Repo();
      await pumpApp(tester, location: '/life/helpers', repoOverride: repo);
      final name = ((fixture('helpers')['items'] as List).first as Map)['name'] as String;
      await _tap(tester, find.text(name));
      await _tap(tester, find.widgetWithText(OutlinedButton, 'Supprimer'));
      await _tap(tester, find.widgetWithText(FilledButton, 'Supprimer'));
      expect(repo.calls.where((c) => c.startsWith('deleteHelper')), hasLength(1));
      expect(find.text('Impossible de joindre le serveur.'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Enregistrer'), findsOneWidget);
    });

    testWidgets('une conversation : boutons distincts et confirmation', (tester) async {
      final repo = _Repo();
      await pumpApp(tester, location: '/assistant', repoOverride: repo);
      await tester.tap(find.byTooltip('Historique des conversations'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip(RegExp('Supprimer « Mon dossier »')));
      await tester.pumpAndSettle();
      expect(repo.calls.where((c) => c.startsWith('deleteConversation')), isEmpty);
      await _tap(tester, find.widgetWithText(FilledButton, 'Supprimer'));
      expect(repo.calls, contains('deleteConversation:c2'));
    });
  });

  group('dire ce qui se passe', () {
    testWidgets('QR code : une révocation qui échoue est dite, le code reste affiché', (tester) async {
      final repo = _Repo()..failRevoke = true;
      await pumpApp(tester, location: '/pass/share', repoOverride: repo);
      expect(find.textContaining('Cochez au moins une rubrique'), findsOneWidget);
      await _tap(tester, find.byType(CheckboxListTile).first);
      expect(find.textContaining('Cochez au moins une rubrique'), findsNothing);
      await _tap(tester, find.text('Voir l’aperçu'));
      await _tap(tester, find.text('Créer le QR code'));
      await _tap(tester, find.text('Révoquer maintenant'));
      expect(find.textContaining('Le QR code fonctionne encore'), findsOneWidget);
      expect(find.text('Révoquer maintenant'), findsOneWidget);
    });

    testWidgets('routine sans nom : le motif est écrit au lieu d’un bouton muet', (tester) async {
      await pumpApp(tester, location: '/profile/needs');
      await _tap(tester, find.text('Ajouter une routine'));
      await _tap(tester, find.widgetWithText(FilledButton, 'Ajouter'));
      expect(find.text('Donnez un nom à la routine.'), findsOneWidget);
    });

    testWidgets('envie trop courte : un exemple au lieu du silence', (tester) async {
      await pumpApp(tester);
      await _tap(tester, find.byTooltip('Créer le plan'));
      expect(find.textContaining('Écrivez votre envie'), findsOneWidget);
    });

    testWidgets('arrêt introuvable : le dire', (tester) async {
      await pumpApp(tester, location: '/profile/mobility');
      await _tap(tester, find.byKey(const Key('home-stop')));
      await tester.enterText(find.byKey(const Key('stop-search')), 'Zzz');
      expect(find.textContaining('Aucun arrêt trouvé'), findsNothing);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(find.textContaining('Aucun arrêt trouvé pour « Zzz »'), findsOneWidget);
    });

    testWidgets('lien inconnu : page en français, retour à l’accueil', (tester) async {
      await pumpApp(tester, location: '/nulle-part');
      expect(find.text('Page introuvable'), findsOneWidget);
      expect(find.textContaining('GoException'), findsNothing);
      await _tap(tester, find.text('Revenir à l’accueil'));
      expect(find.byType(NavigationBar), findsOneWidget);
    });

    testWidgets('sortie : le bouton inactif explique ce qui manque', (tester) async {
      await pumpApp(tester, location: '/together/thread/x/outing');
      expect(find.text('Il manque : l’activité, le lieu, la date, l’heure.'), findsOneWidget);
      await tester.enterText(find.widgetWithText(TextField, 'Activité'), 'Concert');
      await tester.pumpAndSettle();
      expect(find.text('Il manque : le lieu, la date, l’heure.'), findsOneWidget);
    });

    testWidgets('planning : la semaine en cours commence par aujourd’hui', (tester) async {
      await pumpApp(tester, location: '/calendar');
      final now = DateTime.now();
      final today = tester.getTopLeft(find.textContaining('· aujourd’hui')).dy;
      final past = find.text('Plus tôt cette semaine');
      if (now.weekday == DateTime.monday) {
        expect(past, findsNothing);
      } else {
        expect(tester.getTopLeft(past).dy, greaterThan(today));
      }
      // Une autre semaine garde son ordre naturel.
      await tester.tap(find.byTooltip('Période suivante'));
      await tester.pumpAndSettle();
      expect(past, findsNothing);
    });
  });

  test('anneau de focus et piste de progression : contrastes suffisants', () {
    double ratio(Color a, Color b) {
      final x = a.computeLuminance(), y = b.computeLuminance();
      return (x > y ? x + 0.05 : y + 0.05) / (x > y ? y + 0.05 : x + 0.05);
    }

    for (final dark in [false, true]) {
      for (final hc in [false, true]) {
        final t = buildTheme(brightness: dark ? Brightness.dark : Brightness.light, highContrast: hc, reduceMotion: false);
        final p = t.extension<UnlimitedTheme>()!.palette;
        expect(ratio(p.focus, p.surface), greaterThanOrEqualTo(3));
        expect(ratio(p.focus, p.background), greaterThanOrEqualTo(3));
        expect(ratio(p.primary, Color.alphaBlend(t.progressIndicatorTheme.linearTrackColor!, p.background)), greaterThanOrEqualTo(3));
      }
    }
  });
}
