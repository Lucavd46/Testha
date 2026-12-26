import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unlimited/core/api/api_client.dart';
import 'package:unlimited/core/api/life_models.dart';
import 'package:unlimited/design/theme.dart';
import 'package:unlimited/design/tokens.dart';
import 'package:unlimited/design/widgets/common.dart';
import 'package:unlimited/design/widgets/touch_filter.dart';
import 'helpers.dart';

/// Vague 8 : composants communs (attente, vide, échec, réussite, main utilisée, appuis involontaires).
Future<void> _pump(WidgetTester tester, Widget child, {bool reduce = false, Hand hand = Hand.none, bool simplified = false, bool contrast = false, double scale = 1, Size? size}) async {
  if (size != null) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }
  await tester.pumpWidget(ProviderScope(
    child: MaterialApp(
      theme: buildTheme(brightness: Brightness.light, highContrast: contrast, reduceMotion: reduce, hand: hand, simplified: simplified),
      builder: (c, w) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)), child: w!),
      home: child is Scaffold ? child : Scaffold(body: child),
    ),
  ));
}

void main() {
  group('attente', () {
    testWidgets('le squelette est annoncé, et immobile si les animations sont réduites', (tester) async {
      final handle = tester.ensureSemantics();
      for (final kind in SkeletonKind.values) {
        await _pump(tester, AsyncView<int>(value: const AsyncLoading(), builder: (_) => const Text('x'), onRetry: () {}, loadingLabel: 'Chargement du planning', skeleton: kind), reduce: true);
        await tester.pumpAndSettle(); // Ne se terminerait jamais avec une animation en cours.
        expect(find.bySemanticsLabel('Chargement du planning'), findsOneWidget);
      }
      handle.dispose();
    });

    testWidgets('sans réduction, il respire doucement ; un petit écran ne déborde pas', (tester) async {
      await _pump(tester, const Skeleton(kind: SkeletonKind.detail), size: const Size(320, 200));
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.hasRunningAnimations, isTrue);
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('échec : le bon titre et la bonne action', () {
    Future<void> show(WidgetTester tester, Object e, {VoidCallback? retry}) => _pump(tester, AsyncView<int>(value: AsyncError(e, StackTrace.empty), builder: (_) => const SizedBox(), onRetry: retry ?? () {}));

    testWidgets('hors ligne', (tester) async {
      var retried = 0;
      await show(tester, ApiException(null, 'offline', 'Vérifiez votre connexion.'), retry: () => retried++);
      expect(find.text('Pas de connexion'), findsOneWidget);
      expect(find.text('Vérifiez votre connexion.'), findsOneWidget);
      await tester.tap(find.text('Réessayer'));
      expect(retried, 1);
    });
    testWidgets('serveur en panne', (tester) async {
      await show(tester, ApiException(503, 'unavailable', 'Réessayez dans quelques instants.'));
      expect(find.text('Le service ne répond pas'), findsOneWidget);
    });
    testWidgets('introuvable : pas de fausse panne', (tester) async {
      await show(tester, ApiException(404, 'not_found', 'Lieu introuvable'));
      expect(find.text('Introuvable'), findsOneWidget);
    });
    testWidgets('session expirée : « Se reconnecter » ramène à la connexion', (tester) async {
      final h = await pumpApp(tester, location: '/life/routines', repoOverride: _Expired());
      expect(find.text('Votre session a expiré'), findsWidgets);
      await tester.tap(find.text('Se reconnecter').first);
      await tester.pumpAndSettle();
      expect(h.router.routerDelegate.currentConfiguration.matches.last.matchedLocation, '/login');
    });
  });

  testWidgets('écran vide : l’illustration n’est pas lue, le titre et l’action oui ; 320 dp à 200 %', (tester) async {
    final handle = tester.ensureSemantics();
    await _pump(tester, SingleChildScrollView(child: EmptyState(icon: Icons.repeat_rounded, title: 'Aucune routine', body: 'Ajoutez un soin.', action: FilledButton(onPressed: () {}, child: const Text('Ajouter')))),
        size: const Size(320, 568), scale: 2, contrast: true);
    expect(find.descendant(of: find.byType(HorizonScene), matching: find.byType(ExcludeSemantics)), findsWidgets);
    expect(find.bySemanticsLabel('Ajouter'), findsOneWidget);
    handle.dispose();
  });

  testWidgets('réussite : coche, texte et vibration légère ; simple information : pas de vibration', (tester) async {
    final haptics = <Object?>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (c) async {
      if (c.method == 'HapticFeedback.vibrate') haptics.add(c.arguments);
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    late BuildContext ctx;
    await _pump(tester, Builder(builder: (c) { ctx = c; return const SizedBox(); }));
    showMessage(ctx, 'Hors ligne');
    await tester.pumpAndSettle();
    expect(haptics, isEmpty);
    showDone(ctx, 'Note ajoutée');
    await tester.pumpAndSettle();
    expect(haptics, ['HapticFeedbackType.lightImpact']);
    expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);
  });

  group('main utilisée', () {
    Widget row() => HandRow(children: [OutlinedButton(onPressed: () {}, child: const Text('Micro')), FilledButton(onPressed: () {}, child: const Text('Envoyer'))]);
    for (final (hand, left) in [(Hand.none, false), (Hand.right, false), (Hand.left, true)]) {
      testWidgets('$hand : l’action principale est ${left ? 'à gauche' : 'à droite'}', (tester) async {
        await _pump(tester, row(), hand: hand);
        expect(tester.getCenter(find.text('Envoyer')).dx < tester.getCenter(find.text('Micro')).dx, left);
      });
    }
    testWidgets('tablette : la barre reste du côté de la main', (tester) async {
      await _pump(tester, Scaffold(bottomNavigationBar: BottomActionBar(children: [PrimaryAction(label: 'Ajouter', onPressed: () {})])), hand: Hand.left, size: const Size(1024, 768));
      expect(tester.getRect(find.byType(FilledButton)).right, lessThan(600));
    });
  });

  testWidgets('« Voir plus » ne cache qu’en affichage simplifié, et tout reste atteignable', (tester) async {
    const more = MoreContent(about: 'contacts', children: [Text('Contacts')]);
    await _pump(tester, more);
    expect(find.text('Contacts'), findsOneWidget);
    expect(find.textContaining('Voir plus'), findsNothing);
    await _pump(tester, more, simplified: true);
    await tester.pumpAndSettle();
    expect(find.text('Contacts'), findsNothing);
    await tester.tap(find.text('Voir plus : contacts'));
    await tester.pumpAndSettle();
    expect(find.text('Contacts'), findsOneWidget);
    expect(find.text('Voir moins'), findsOneWidget);
  });

  testWidgets('titre de barre : entier à 200 % sur 320 dp', (tester) async {
    for (final title in ['Mode autonomie maximale', 'Affichage et accessibilité', 'Partager et synchroniser']) {
      await _pump(tester, Scaffold(appBar: AppBar(leading: const BackButton(), title: BarTitle(title), actions: [IconButton(onPressed: () {}, icon: const Icon(Icons.refresh))])), scale: 2, size: const Size(320, 568));
      final text = tester.renderObject<RenderBox>(find.text(title));
      expect(text.size.height, lessThanOrEqualTo(kToolbarHeight));
      expect((tester.widget<RichText>(find.descendant(of: find.text(title), matching: find.byType(RichText)))).overflow, isNot(TextOverflow.ellipsis));
    }
  });

  group('sans geste compliqué', () {
    testWidgets('un appui d’une seconde sur un bouton icône fonctionne (l’info-bulle ne le vole plus)', (tester) async {
      var n = 0;
      await _pump(tester, Center(child: IconButton(tooltip: 'Actualiser', onPressed: () => n++, icon: const Icon(Icons.refresh))));
      final g = await tester.startGesture(tester.getCenter(find.byType(IconButton)));
      await tester.pump(const Duration(seconds: 1));
      await g.up();
      await tester.pumpAndSettle();
      expect(n, 1);
    });

    testWidgets('un formulaire en feuille ne se ferme pas en le tirant ; Échap et « Fermer » demandent d’abord', (tester) async {
      final field = TextEditingController();
      late BuildContext ctx;
      await _pump(tester, Builder(builder: (c) { ctx = c; return const SizedBox.expand(); }));
      showAppSheet<void>(ctx, title: 'Nouvel élément', form: true, builder: (_) => UnsavedGuard(value: () => field.text, child: TextField(controller: field)));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Kiné');
      await tester.fling(find.text('Nouvel élément'), const Offset(0, 500), 2000);
      await tester.pumpAndSettle();
      expect(find.text('Nouvel élément'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('Quitter sans enregistrer ?'), findsOneWidget);
      await tester.tap(find.text('Continuer'));
      await tester.pumpAndSettle();
      expect(field.text, 'Kiné');
      await tester.tap(find.byTooltip('Fermer'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Quitter'));
      await tester.pumpAndSettle();
      expect(find.text('Nouvel élément'), findsNothing);
    });

    testWidgets('réglage par pas : boutons, bornes, noms distincts', (tester) async {
      var v = 2;
      await _pump(tester, StatefulBuilder(builder: (_, set) => StepperField(label: 'Marche', value: v, min: 1, max: 3, format: (v) => '$v km', onChanged: (x) => set(() => v = x))));
      await tester.tap(find.byTooltip('Augmenter : Marche'));
      await tester.pump();
      expect(find.text('3 km'), findsOneWidget);
      expect(tester.widget<IconButton>(find.widgetWithIcon(IconButton, Icons.add_rounded)).onPressed, isNull);
    });
  });

  group('appuis involontaires', () {
    late int n;
    Future<void> pump(WidgetTester tester, {int repeat = 0, int hold = 0}) {
      n = 0;
      return _pump(tester, TouchFilter(repeatDelay: repeat, holdDelay: hold, child: ListView(children: [FilledButton(onPressed: () => n++, child: const Text('Envoyer')), const SizedBox(height: 2000)])));
    }

    Future<void> press(WidgetTester tester, int ms) async {
      final g = await tester.startGesture(tester.getCenter(find.text('Envoyer')));
      await tester.pump(Duration(milliseconds: ms));
      await g.up(timeStamp: Duration(milliseconds: ms));
      await tester.pump();
    }

    testWidgets('par défaut, rien ne change', (tester) async {
      await pump(tester);
      await press(tester, 20);
      await press(tester, 20);
      expect(n, 2);
    });
    testWidgets('appuis répétés ignorés, puis de nouveau acceptés ; TalkBack n’est jamais ralenti', (tester) async {
      final handle = tester.ensureSemantics();
      await pump(tester, repeat: 500);
      await press(tester, 20);
      await press(tester, 20);
      expect(n, 1);
      tester.semantics.tap(find.semantics.byLabel('Envoyer'));
      await tester.pump();
      expect(n, 2);
      await tester.pump(const Duration(milliseconds: 600));
      await press(tester, 20);
      expect(n, 3);
      await tester.pump(const Duration(seconds: 1));
      handle.dispose();
    });
    testWidgets('effleurement ignoré, appui tenu accepté, défilement libre', (tester) async {
      await pump(tester, hold: 400);
      await press(tester, 100);
      expect(n, 0);
      await press(tester, 450);
      expect(n, 1);
      await tester.fling(find.byType(ListView), const Offset(0, -300), 1500);
      await tester.pumpAndSettle();
      expect(tester.state<ScrollableState>(find.byType(Scrollable)).position.pixels, greaterThan(200));
    });
  });
}

class _Expired extends FakeRepository {
  @override
  Future<List<LifeRoutine>> routines() async => throw ApiException(401, 'unauthorized', 'Reconnectez-vous.');
}
