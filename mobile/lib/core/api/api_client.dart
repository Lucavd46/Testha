import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../auth/token_storage.dart';
import '../settings/app_settings.dart';
import '../settings/env_config.dart';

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
    switch (e.type) {
      case DioExceptionType.connectionError:
        return ApiException(null, 'offline', 'Impossible de joindre le serveur. Vérifiez votre connexion Internet (Wi-Fi ou données mobiles), puis réessayez.');
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
        return ApiException(null, 'timeout', 'La connexion au serveur prend trop de temps. Vérifiez votre réseau, puis réessayez.');
      case DioExceptionType.receiveTimeout:
        return ApiException(null, 'timeout', 'Le serveur met du temps à répondre (il redémarre peut-être). Réessayez dans quelques secondes.');
      case DioExceptionType.badCertificate:
        return ApiException(null, 'tls', 'Connexion sécurisée impossible : le certificat du serveur n’est pas valide. Vos données n’ont pas été envoyées.');
      default:
        break;
    }
    if (status == 502 || status == 503 || status == 504) {
      return ApiException(status, 'unavailable', 'Le serveur est momentanément indisponible. Réessayez dans quelques instants.');
    }
    if (status == 429) return ApiException(status, 'rate_limited', 'Trop de tentatives. Patientez quelques minutes avant de réessayer.');
    if (status != null && status >= 500) return ApiException(status, 'server', 'Le serveur a rencontré un problème ($status). Réessayez plus tard.');
    return ApiException(status, 'http', 'Le serveur a répondu avec une erreur (${status ?? '?'}).');
  }
}

/// Erreur passagère : la requête n'a pas atteint l'API (réseau, réveil du serveur, passerelle).
/// Rejouer est alors sans risque, même pour une inscription : l'API n'a rien traité.
bool isTransient(DioException e) {
  if (e.type == DioExceptionType.connectionError || e.type == DioExceptionType.connectionTimeout) return true;
  final s = e.response?.statusCode;
  // 502/503/504 renvoyés par la passerelle de l'hébergeur (pas de corps d'erreur UNLIMITED).
  final fromApi = e.response?.data is Map && (e.response!.data as Map)['error'] is Map;
  return (s == 502 || s == 503 || s == 504) && !fromApi;
}

/// Délais entre les tentatives automatiques (le serveur de bêta peut être en veille).
const kRetryDelays = [Duration(seconds: 2), Duration(seconds: 5)];

final tokenStorageProvider = Provider<TokenStorage>((ref) => SecureTokenStorage());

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
  final baseUrl = ref.watch(settingsProvider.select((s) => s.apiUrl));
  if (EnvPolicy.current.check(baseUrl) != null) return false;
  try {
    final r = await Dio(BaseOptions(connectTimeout: const Duration(seconds: 20), receiveTimeout: const Duration(seconds: 60))).get('$baseUrl/health');
    return r.statusCode == 200;
  } catch (_) {
    return false;
  }
});

/// Réglages publics de l'inscription (code d'invitation exigé pendant la bêta privée).
final authConfigProvider = FutureProvider<bool>((ref) async {
  final r = await ref.watch(apiProvider).get('/auth/config');
  return (r as Map)['inviteRequired'] == true;
});

final dioProvider = Provider<Dio>((ref) {
  final baseUrl = ref.watch(settingsProvider.select((s) => s.apiUrl));
  final storage = ref.watch(tokenStorageProvider);
  final dio = Dio(BaseOptions(
    baseUrl: '$baseUrl/api/v1',
    connectTimeout: const Duration(seconds: 10),
    receiveTimeout: const Duration(seconds: 30),
    contentType: 'application/json',
  ));
  Future<String?>? refreshing;

  Future<String?> doRefresh() async {
    final t = await storage.read();
    if (t.refresh == null) return null;
    try {
      if (EnvPolicy.current.check(baseUrl) != null) return null;
      final r = await Dio(BaseOptions(baseUrl: '$baseUrl/api/v1')).post('/auth/refresh', data: {'refreshToken': t.refresh});
      await storage.write(access: r.data['accessToken'] as String, refresh: r.data['refreshToken'] as String);
      return r.data['accessToken'] as String;
    } catch (_) {
      await storage.clear();
      ref.read(sessionExpiredProvider.notifier).bump();
      return null;
    }
  }

  dio.interceptors.add(InterceptorsWrapper(
    onRequest: (options, handler) async {
      // Garde-fou : aucune requête vers un serveur non autorisé (HTTP ou hôte non approuvé en production).
      final refusal = EnvPolicy.current.check(options.baseUrl);
      if (refusal != null) {
        return handler.reject(DioException(requestOptions: options, type: DioExceptionType.cancel, error: refusal, message: refusal));
      }
      if (!options.path.startsWith('/auth/')) {
        final t = await storage.read();
        if (t.access != null) options.headers['authorization'] = 'Bearer ${t.access}';
      }
      handler.next(options);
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
        refreshing ??= doRefresh().whenComplete(() => refreshing = null);
        final token = await refreshing;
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
