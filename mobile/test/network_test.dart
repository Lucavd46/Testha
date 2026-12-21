import 'dart:convert';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unlimited/core/api/api_client.dart';
import 'package:unlimited/core/auth/token_storage.dart';
import 'package:unlimited/core/settings/app_settings.dart';
import 'helpers.dart';

/// Adaptateur HTTP scripté : chaque appel consomme la réponse suivante (ou une erreur réseau).
class ScriptedAdapter implements HttpClientAdapter {
  final List<Object> script; // int = code HTTP (avec corps JSON optionnel), DioExceptionType = erreur réseau
  final calls = <String>[];
  final authorization = <Object?>[];
  ScriptedAdapter(this.script);

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    calls.add('${options.method} ${options.path}');
    authorization.add(options.headers['authorization']);
    final next = script.removeAt(0);
    if (next is DioExceptionType) throw DioException(requestOptions: options, type: next);
    final (status, body) = next is (int, Map) ? (next.$1, next.$2) : (next as int, <String, dynamic>{});
    return ResponseBody.fromString(jsonEncode(body), status, headers: {
      Headers.contentTypeHeader: ['application/json'],
    });
  }

  @override
  void close({bool force = false}) {}
}

Future<(Api, ScriptedAdapter)> apiWith(List<Object> script, {MemoryTokenStorage? storage}) async {
  SharedPreferences.setMockInitialValues({});
  final sp = await SharedPreferences.getInstance();
  final c = ProviderContainer(overrides: [
    sharedPrefsProvider.overrideWithValue(sp),
    tokenStorageProvider.overrideWithValue(storage ?? MemoryTokenStorage()),
  ]);
  addTearDown(c.dispose);
  final dio = c.read(dioProvider);
  final adapter = ScriptedAdapter(script);
  dio.httpClientAdapter = adapter;
  return (Api(dio), adapter);
}

void main() {
  setUp(() => retryDelay = (_) => Duration.zero);

  group('Réseau — nouvelles tentatives', () {
    test('serveur qui se réveille : la lecture est rejouée puis réussit', () async {
      final (api, a) = await apiWith([503, (200, {'ok': true})]);
      expect(await api.get('/home'), {'ok': true});
      expect(a.calls, ['GET /home', 'GET /home']);
    });

    for (final status in [502, 503, 504]) {
      test('inscription : jamais rejouée après une passerelle $status', () async {
        final (api, a) = await apiWith([status]);
        await expectLater(api.post('/auth/register', {'email': 'x'}),
            throwsA(isA<ApiException>().having((e) => e.code, 'code', 'unavailable')
                .having((e) => e.message, 'message', contains('Essayez de vous connecter'))));
        expect(a.calls, ['POST /auth/register']);
      });
    }

    test('coupure réseau : création de plan non rejouée', () async {
      final (api, a) = await apiWith([DioExceptionType.connectionError]);
      await expectLater(api.post('/planner/plan'),
          throwsA(isA<ApiException>().having((e) => e.code, 'code', 'offline')));
      expect(a.calls, ['POST /planner/plan']);
    });

    test('PATCH, PUT et DELETE ne sont pas rejoués après une passerelle', () async {
      final (api, a) = await apiWith([504, 504, 504]);
      await expectLater(api.patch('/me/profile', {}), throwsA(isA<ApiException>()));
      await expectLater(api.put('/me/profile', {}), throwsA(isA<ApiException>()));
      await expectLater(api.delete('/life/routines/x'), throwsA(isA<ApiException>()));
      expect(a.calls, ['PATCH /me/profile', 'PUT /me/profile', 'DELETE /life/routines/x']);
    });

    test('coupure réseau : deux nouvelles tentatives au maximum, puis message clair', () async {
      final (api, a) = await apiWith([DioExceptionType.connectionError, DioExceptionType.connectionError, DioExceptionType.connectionError]);
      await expectLater(api.get('/home'), throwsA(isA<ApiException>().having((e) => e.code, 'code', 'offline').having((e) => e.message, 'message', contains('connexion Internet'))));
      expect(a.calls.length, 3);
    });

    test('erreur de l’API (409, 503 avec corps UNLIMITED) : jamais rejouée', () async {
      final (api, a) = await apiWith([
        (409, {'error': {'code': 'email_taken', 'message': 'Un compte existe déjà avec cette adresse'}}),
      ]);
      await expectLater(api.post('/auth/register'), throwsA(isA<ApiException>().having((e) => e.code, 'code', 'email_taken')));
      expect(a.calls.length, 1);
      final (api2, a2) = await apiWith([
        (503, {'error': {'code': 'maintenance', 'message': 'Maintenance'}}),
      ]);
      await expectLater(api2.get('/home'), throwsA(isA<ApiException>().having((e) => e.code, 'code', 'maintenance')));
      expect(a2.calls.length, 1);
    });

    test('délai de réponse dépassé : pas rejoué (la requête a pu être traitée)', () async {
      final (api, a) = await apiWith([DioExceptionType.receiveTimeout]);
      await expectLater(api.post('/auth/register'), throwsA(isA<ApiException>().having((e) => e.code, 'code', 'timeout')));
      expect(a.calls.length, 1);
    });
  });

  group('Réseau — renouvellement de session', () {
    Future<MemoryTokenStorage> signedIn() async {
      final storage = MemoryTokenStorage();
      await storage.write(access: 'old-access', refresh: 'old-refresh');
      return storage;
    }

    test('503 pendant le refresh : conservation des jetons et erreur réseau', () async {
      final storage = await signedIn();
      final (api, a) = await apiWith([401, 503], storage: storage);
      await expectLater(api.get('/home'),
          throwsA(isA<ApiException>().having((e) => e.code, 'code', 'unavailable')));
      expect(await storage.read(), (access: 'old-access', refresh: 'old-refresh'));
      expect(a.calls, ['GET /home', 'POST /auth/refresh']);
    });

    test('refresh concurrent 409 : conservation de la session', () async {
      final storage = await signedIn();
      final (api, a) = await apiWith([
        401, (409, {'error': {'code': 'refresh_in_progress', 'message': 'Réessayez'}}),
      ], storage: storage);
      await expectLater(api.get('/home'),
          throwsA(isA<ApiException>().having((e) => e.code, 'code', 'refresh_in_progress')));
      expect(await storage.read(), (access: 'old-access', refresh: 'old-refresh'));
      expect(a.calls.length, 2);
    });

    test('refus explicite invalid_refresh : effacement des jetons', () async {
      final storage = await signedIn();
      final (api, a) = await apiWith([
        401, (401, {'error': {'code': 'invalid_refresh', 'message': 'Session expirée'}}),
      ], storage: storage);
      await expectLater(api.get('/home'), throwsA(isA<ApiException>()));
      expect(await storage.read(), (access: null, refresh: null));
      expect(a.calls.length, 2);
    });

    test('refresh réussi : rejoue la requête refusée avec le nouveau jeton', () async {
      final storage = await signedIn();
      final (api, a) = await apiWith([
        401, (200, {'accessToken': 'new-access', 'refreshToken': 'new-refresh'}), (200, {'ok': true}),
      ], storage: storage);
      expect(await api.get('/home'), {'ok': true});
      expect(await storage.read(), (access: 'new-access', refresh: 'new-refresh'));
      expect(a.calls, ['GET /home', 'POST /auth/refresh', 'GET /home']);
      expect(a.authorization, ['Bearer old-access', null, 'Bearer new-access']);
    });
  });

  group('Réseau — messages', () {
    DioException err(DioExceptionType t, [int? status]) {
      final ro = RequestOptions(path: '/x');
      return DioException(requestOptions: ro, type: t, response: status == null ? null : Response(requestOptions: ro, statusCode: status));
    }

    test('certificat invalide, 429, 500, passerelle', () {
      expect(ApiException.from(err(DioExceptionType.badCertificate)).code, 'tls');
      expect(ApiException.from(err(DioExceptionType.badResponse, 429)).code, 'rate_limited');
      expect(ApiException.from(err(DioExceptionType.badResponse, 500)).code, 'server');
      expect(ApiException.from(err(DioExceptionType.badResponse, 504)).code, 'unavailable');
      expect(ApiException.from(err(DioExceptionType.connectionTimeout)).code, 'timeout');
    });
  });

  group('Écrans', () {
    testWidgets('serveur injoignable : bandeau avec « Réessayer »', (tester) async {
      await pumpApp(tester, signedIn: false, location: '/login', serverUp: false);
      expect(find.textContaining('Serveur injoignable'), findsOneWidget);
      expect(find.widgetWithText(TextButton, 'Réessayer'), findsOneWidget);
    });

    testWidgets('bêta privée : champ « Code d’invitation » à l’inscription', (tester) async {
      await pumpApp(tester, signedIn: false, location: '/register', inviteRequired: true);
      expect(find.text('Code d’invitation'), findsOneWidget);
      expect(find.textContaining('Serveur injoignable'), findsNothing);
    });

    testWidgets('inscription sur écran étroit, texte 200 % : consigne et visibilité du mot de passe', (tester) async {
      await pumpApp(tester, signedIn: false, location: '/register',
          serverUp: false, inviteRequired: true, textScale: 2.0, size: const Size(320, 640));
      final password = find.byWidgetPredicate((w) =>
          w is TextField && w.decoration?.labelText == 'Mot de passe');
      await tester.scrollUntilVisible(password, 180, maxScrolls: 25, scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      final field = tester.widget<TextField>(password);
      expect(field.decoration?.helperMaxLines, greaterThan(1));
      expect(field.decoration?.helperText, contains('un chiffre'));
      expect(field.obscureText, isTrue);
      final show = find.byTooltip('Afficher le mot de passe');
      await tester.ensureVisible(show);
      await tester.tap(show);
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(password).obscureText, isFalse);
      expect(find.byTooltip('Masquer le mot de passe'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('inscription ouverte : pas de champ de code', (tester) async {
      await pumpApp(tester, signedIn: false, location: '/register');
      expect(find.textContaining('Code d’invitation'), findsNothing);
    });
  });
}
