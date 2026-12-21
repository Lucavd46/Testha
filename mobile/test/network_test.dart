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
  ScriptedAdapter(this.script);

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    calls.add('${options.method} ${options.path}');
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

Future<(Api, ScriptedAdapter)> apiWith(List<Object> script) async {
  SharedPreferences.setMockInitialValues({});
  final sp = await SharedPreferences.getInstance();
  final c = ProviderContainer(overrides: [
    sharedPrefsProvider.overrideWithValue(sp),
    tokenStorageProvider.overrideWithValue(MemoryTokenStorage()),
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
    test('serveur qui se réveille (503 de la passerelle) : réessaie puis réussit', () async {
      final (api, a) = await apiWith([503, (201, {'ok': true})]);
      expect(await api.post('/auth/register', {'email': 'x'}), {'ok': true});
      expect(a.calls, ['POST /auth/register', 'POST /auth/register']);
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

    testWidgets('inscription ouverte : pas de champ de code', (tester) async {
      await pumpApp(tester, signedIn: false, location: '/register');
      expect(find.textContaining('Code d’invitation'), findsNothing);
    });
  });
}
