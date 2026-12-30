import '../../seuil.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../auth/token_storage.dart';
import '../demo/demo_server.dart';
import '../settings/app_settings.dart';
import '../settings/env_config.dart';
import 'account_models.dart';

export '../settings/env_config.dart' show EnvPolicy;

/// Erreur présentable à l'utilisateur (message déjà en français).
class ApiException implements Exception {
  final int? status;
  final String code;
  final String message;
  final Map<String, String> fields;
  /// Détails structurés renvoyés par l'API (ex. plan recalculé pour `plan_changed`).
  final Map<String, dynamic> details;
  ApiException(this.status, this.code, this.message, [this.fields = const {}, this.details = const {}]);
  @override
  String toString() => message;

  static ApiException from(Object e) {
    if (e is ApiException) return e;
    if (e is DioException) {
      final data = e.response?.data;
      if (data is Map && data['error'] is Map) {
        final err = data['error'] as Map;
        final fields = <String, String>{};
        for (final f in (err['fields'] as List? ?? const [])) {
          fields[(f as Map)['path'] as String] = f['message'] as String;
        }
        return ApiException(e.response?.statusCode, err['code'] as String? ?? 'error', err['message'] as String? ?? 'Erreur', fields,
            (err['details'] as Map?)?.cast<String, dynamic>() ?? const {});
      }
      if (e.type == DioExceptionType.cancel && e.error is String) {
        return ApiException(null, 'server_not_allowed', e.error as String);
      }
      return networkError(e);
    }
    return ApiException(null, 'unknown', 'Une erreur inattendue est survenue.');
  }

  /// Erreurs réseau ou d'infrastructure (pas de corps d'erreur de l'API) : message clair et actionnable.
  static ApiException networkError(DioException e) {
    final status = e.response?.statusCode;
    final readOnly = _isReadOnly(e.requestOptions.method);
    final uncertain = e.requestOptions.path == '/auth/register'
        ? 'L’inscription a peut-être abouti. Essayez de vous connecter avant de recréer un compte.'
        : 'L’action a peut-être abouti. Vérifiez son résultat avant de la relancer.';
    switch (e.type) {
      case DioExceptionType.connectionError:
        return ApiException(null, 'offline', readOnly
            ? 'Impossible de joindre le serveur. Vérifiez votre connexion Internet (Wi-Fi ou données mobiles), puis réessayez.'
            : 'Connexion au serveur interrompue. Vérifiez votre connexion Internet. $uncertain');
      case DioExceptionType.connectionTimeout:
        return ApiException(null, 'timeout', 'La connexion au serveur prend trop de temps. Vérifiez votre réseau, puis réessayez.');
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
        return ApiException(null, 'timeout', readOnly
            ? 'Le serveur met du temps à répondre. Réessayez dans quelques secondes.'
            : 'Aucune confirmation du serveur. $uncertain');
      case DioExceptionType.badCertificate:
        return ApiException(null, 'tls', 'Connexion sécurisée impossible : le certificat du serveur n’est pas valide. Vos données n’ont pas été envoyées.');
      default:
        break;
    }
    if (status == 502 || status == 503 || status == 504) {
      return ApiException(status, 'unavailable', readOnly
          ? 'Le serveur est momentanément indisponible. Réessayez dans quelques instants.'
          : 'Le serveur est momentanément indisponible. $uncertain');
    }
    if (status == 429) return ApiException(status, 'rate_limited', 'Trop de tentatives. Patientez quelques minutes avant de réessayer.');
    if (status != null && status >= 500) {
      return ApiException(status, 'server', readOnly
          ? 'Le serveur a rencontré un problème ($status). Réessayez plus tard.'
          : 'Le serveur a rencontré un problème ($status). $uncertain');
    }
    return ApiException(status, 'http', 'Le serveur a répondu avec une erreur (${status ?? '?'}).');
  }
}

/// Seules les lectures peuvent être rejouées automatiquement sans mécanisme d'idempotence.
bool _isReadOnly(String method) => const {'GET', 'HEAD', 'OPTIONS'}.contains(method.toUpperCase());

/// Une coupure ou une passerelle 502/503/504 ne prouve pas qu'une mutation n'a pas
/// été traitée. Ne jamais rejouer POST/PATCH/PUT/DELETE sur ces erreurs.
bool isTransient(DioException e) {
  if (!_isReadOnly(e.requestOptions.method)) return false;
  if (e.type == DioExceptionType.connectionError || e.type == DioExceptionType.connectionTimeout) return true;
  final s = e.response?.statusCode;
  // 502/503/504 renvoyés par la passerelle de l'hébergeur (pas de corps d'erreur UNLIMITED).
  final fromApi = e.response?.data is Map && (e.response!.data as Map)['error'] is Map;
  return (s == 502 || s == 503 || s == 504) && !fromApi;
}

/// Délais entre les tentatives automatiques (le serveur de bêta peut être en veille).
const kRetryDelays = [Duration(seconds: 2), Duration(seconds: 5)];

final tokenStorageProvider = Provider<TokenStorage>((ref) => ref.watch(isolatedTrialProvider) ? MemoryTokenStorage() : SecureTokenStorage());

/// Notifié quand la session devient invalide (refresh refusé) : l'app revient à l'écran de connexion.
final sessionExpiredProvider = NotifierProvider<_Tick, int>(_Tick.new);

class _Tick extends Notifier<int> {
  @override
  int build() => 0;
  void bump() => state++;
}

/// Délai avant la tentative n° [attempt] (remplaçable dans les tests).
Duration Function(int attempt) retryDelay = (attempt) => kRetryDelays[attempt];

/// Réveille le serveur dès l'écran de connexion (hébergement de bêta mis en veille quand il est inutilisé).
/// Vrai si le serveur répond ; ne lève jamais d'exception.
final serverWarmupProvider = FutureProvider<bool>((ref) async {
  if (ref.watch(isolatedTrialProvider)) return false;
  final baseUrl = ref.watch(settingsProvider.select((s) => s.apiUrl));
  if (EnvPolicy.current.check(baseUrl) != null) return false;
  try {
    final r = await Dio(BaseOptions(connectTimeout: const Duration(seconds: 20), receiveTimeout: const Duration(seconds: 60))).get('$baseUrl/health');
    return r.statusCode == 200;
  } catch (_) {
    return false;
  }
});

/// Réglages publics de l'inscription : code d'invitation exigé pendant la bêta privée, âge minimal.
final authConfigProvider = FutureProvider<AuthConfig>((ref) async => AuthConfig.fromJson((await ref.watch(apiProvider).get('/auth/config') as Map).cast()));

final demoServerProvider = Provider<DemoServer>((ref) => DemoServer());

final dioProvider = Provider<Dio>((ref) {
  final baseUrl = ref.watch(settingsProvider.select((s) => s.apiUrl));
  final storage = ref.watch(tokenStorageProvider);
  final dio = Dio(BaseOptions(
    baseUrl: '$baseUrl/api/v1',
    followRedirects: false,
    connectTimeout: const Duration(seconds: 10),
    receiveTimeout: const Duration(seconds: 30),
    contentType: 'application/json',
  ));
  // Mode essai : la couche réseau est remplacée, aucune requête ne quitte l'appareil.
  final demo = ref.watch(settingsProvider.select((s) => s.demo));
  final beta = ref.watch(seuilProvider);
  final strict = beta && !demo;
  if (strict) dio.options.headers['X-Seuil-Catalogue'] = 'nancy-v1';
  if (demo) dio.httpClientAdapter = ref.watch(demoServerProvider);
  Future<String?>? refreshing;

  Future<String?> doRefresh(String? expectedAccess) async {
    final t = await storage.read();
    if (t.refresh == null || (!demo && t.refresh == 'essai') || t.access != expectedAccess) return null;
    try {
      if (EnvPolicy.current.check(baseUrl) != null) return null;
      // Même client et mêmes délais. /auth/refresh est exclu du refresh automatique
      // et les mutations ne sont pas rejouées sur une panne réseau.
      final r = await dio.post('/auth/refresh', data: {'refreshToken': t.refresh});
      // Déconnexion (ou autre compte) pendant l'attente : ne pas réécrire une session effacée.
      if ((await storage.read()).refresh != t.refresh) return null;
      await storage.write(access: r.data['accessToken'] as String, refresh: r.data['refreshToken'] as String);
      return r.data['accessToken'] as String;
    } on DioException catch (e) {
      // La session ne doit être effacée que sur un refus explicite de l'API,
      // pas sur un timeout, une perte de réseau, une 409 de concurrence ou une 5xx.
      final error = ApiException.from(e);
      if (error.status == 401 && error.code == 'invalid_refresh' && (await storage.read()).refresh == t.refresh) {
        await storage.clear();
        ref.read(sessionExpiredProvider.notifier).bump();
        return null;
      }
      rethrow;
    }
  }

  dio.interceptors.add(InterceptorsWrapper(
    onRequest: (options, handler) async {
      // Garde-fou : aucune requête vers un serveur non autorisé (HTTP ou hôte non approuvé en production).
      final refusal = EnvPolicy.current.check(options.baseUrl) ??
          (options.uri.origin != Uri.parse(baseUrl).origin ? 'Serveur différent de celui de la session.' : null);
      if (refusal != null) {
        return handler.reject(DioException(requestOptions: options, type: DioExceptionType.cancel, error: refusal, message: refusal));
      }
      if (!options.path.startsWith('/auth/')) {
        final t = await storage.read();
        // Une tentative différée ne doit pas migrer vers un autre compte.
        final prior = options.headers['authorization'];
        if ((options.extra['attempt'] != null || options.extra['retried'] == true) &&
            prior != (t.access == null ? null : 'Bearer ${t.access}')) {
          return handler.reject(DioException(requestOptions: options, type: DioExceptionType.cancel, error: 'Session modifiée. Relancez la demande.'));
        }
        if (t.access != null && (demo || t.access != 'essai')) options.headers['authorization'] = 'Bearer ${t.access}';
      }
      handler.next(options);
    },
    onResponse: (response, handler) {
      if (beta && demo) clearTrialClaims(response.data);
      final req = response.requestOptions;
      if (strict && req.method == 'GET' &&
          RegExp(r'^/?(home|places|events|favorites|planner|outing-sessions|outings)(/|$)').hasMatch(req.path) &&
          (response.headers.value('X-Seuil-Catalogue') != 'nancy-v1' || response.headers.value('X-Seuil-Evidence') != 'v1' || containsDemo(response.data))) {
        return handler.reject(DioException(requestOptions: req, response: Response(
          requestOptions: req, statusCode: 409,
          data: {'error': {'code': 'catalogue', 'message': 'Catalogue de Nancy indisponible. Vérifiez la version du serveur.'}},
        )));
      }
      handler.next(response);
    },
    onError: (e, handler) async {
      final req = e.requestOptions;
      // Nouvelle tentative automatique sur erreur passagère (réseau instable, serveur qui se réveille).
      final attempt = (req.extra['attempt'] as int?) ?? 0;
      if (isTransient(e) && attempt < kRetryDelays.length) {
        await Future<void>.delayed(retryDelay(attempt));
        req.extra['attempt'] = attempt + 1;
        try {
          return handler.resolve(await dio.fetch(req));
        } on DioException catch (e2) {
          return handler.next(e2);
        }
      }
      if (e.response?.statusCode == 401 && !req.path.startsWith('/auth/') && req.extra['retried'] != true) {
        final current = await storage.read();
        if (req.headers['authorization'] != (current.access == null ? null : 'Bearer ${current.access}')) {
          return handler.next(e);
        }
        refreshing ??= doRefresh(current.access).whenComplete(() => refreshing = null);
        String? token;
        try {
          token = await refreshing;
        } on DioException catch (refreshError) {
          // L'utilisateur reste connecté localement et voit la véritable panne.
          return handler.next(refreshError);
        } catch (_) {
          // Une réponse invalide ne doit pas laisser la requête Dio en attente.
          return handler.next(e);
        }
        if (token != null) {
          req.headers['authorization'] = 'Bearer $token';
          req.extra['retried'] = true;
          try {
            return handler.resolve(await dio.fetch(req));
          } on DioException catch (e2) {
            return handler.next(e2);
          }
        }
      }
      handler.next(e);
    },
  ));
  return dio;
});

/// Petite façade typée au-dessus de Dio ; toutes les erreurs deviennent des [ApiException].
class Api {
  final Dio dio;
  Api(this.dio);

  Future<dynamic> get(String path, {Map<String, dynamic>? query}) => _wrap(() => dio.get(path, queryParameters: query));
  Future<dynamic> post(String path, [Object? body]) => _wrap(() => dio.post(path, data: body ?? {}));
  Future<dynamic> patch(String path, Object body) => _wrap(() => dio.patch(path, data: body));
  Future<dynamic> put(String path, [Object? body]) => _wrap(() => dio.put(path, data: body ?? {}));
  Future<dynamic> delete(String path, [Object? body]) => _wrap(() => dio.delete(path, data: body));

  Future<dynamic> _wrap(Future<Response> Function() f) async {
    try {
      return (await f()).data;
    } catch (e) {
      throw ApiException.from(e);
    }
  }
}

final apiProvider = Provider<Api>((ref) => Api(ref.watch(dioProvider)));

bool containsDemo(Object? value) {
  if (value is List) return value.any(containsDemo);
  if (value is Map) return value['isDemo'] == true || value.values.any(containsDemo);
  return false;
}

// Le jeu d’essai antérieur à J7 ne fournit aucune échéance pour ses badges.
// Les fiches et les listes doivent rester aussi prudentes l’une que l’autre.
void clearTrialClaims(Object? data) {
  if (data is List) {
    for (final item in data) {
      clearTrialClaims(item);
    }
  } else if (data is Map<String, dynamic>) {
    if (data.containsKey('accessLevel') && data['accessLevel'] != 'not_accessible') {
      data['accessLevel'] = 'unknown';
      if (data.containsKey('compatible')) data['compatible'] = false;
    }
    for (final child in data.values) {
      clearTrialClaims(child);
    }
  }
}
