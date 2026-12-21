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
      if (e.type == DioExceptionType.connectionError || e.type == DioExceptionType.connectionTimeout || e.type == DioExceptionType.receiveTimeout) {
        return ApiException(null, 'offline', 'Impossible de joindre le serveur. Vérifiez votre connexion ou l’adresse du serveur.');
      }
      return ApiException(e.response?.statusCode, 'http', 'Le serveur a répondu avec une erreur (${e.response?.statusCode ?? '?'}).');
    }
    return ApiException(null, 'unknown', 'Une erreur inattendue est survenue.');
  }
}

final tokenStorageProvider = Provider<TokenStorage>((ref) => SecureTokenStorage());

/// Notifié quand la session devient invalide (refresh refusé) : l'app revient à l'écran de connexion.
final sessionExpiredProvider = NotifierProvider<_Tick, int>(_Tick.new);

class _Tick extends Notifier<int> {
  @override
  int build() => 0;
  void bump() => state++;
}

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
