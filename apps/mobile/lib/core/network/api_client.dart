import 'dart:async';
import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../config/app_config.dart';
import '../storage/secure_token_storage.dart';

class ApiException implements Exception {
  ApiException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  bool get isNetwork => statusCode == null;

  @override
  String toString() => message;
}

enum _RefreshResult { refreshed, rejected, unavailable }

class ApiClient {
  ApiClient(this._storage, {void Function()? onSessionExpired})
      : _onSessionExpired = onSessionExpired,
        dio = Dio(
          BaseOptions(
            baseUrl: AppConfig.apiBaseUrl,
            connectTimeout: const Duration(seconds: 12),
            receiveTimeout: const Duration(seconds: 20),
            headers: const {'Content-Type': 'application/json'},
          ),
        ) {
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) async {
          // The server address can change at runtime (Settings → Server).
          options.baseUrl = AppConfig.apiBaseUrl;
          final token = await _storage.getAccessToken();
          if (token != null && token.isNotEmpty) {
            options.headers['Authorization'] = 'Bearer $token';
          }
          handler.next(options);
        },
        onError: (error, handler) async {
          final status = error.response?.statusCode;
          final requestOptions = error.requestOptions;
          final alreadyRetried = requestOptions.extra['retried'] == true;
          final path = requestOptions.path;
          final isAuthFlow = path.contains('/auth/refresh') ||
              path.startsWith('/auth/login') ||
              path.startsWith('/auth/otp/') ||
              path.startsWith('/auth/password') ||
              path.startsWith('/auth/recovery') ||
              // Password confirmations answer 401 for a wrong password, not an expired session.
              path.startsWith('/users/me/identity-key') ||
              (path == '/users/me' && requestOptions.method == 'DELETE');

          if (status == 401 && !alreadyRetried && !isAuthFlow && requestOptions.headers.containsKey('Authorization')) {
            final result = await _refresh();
            if (result == _RefreshResult.refreshed) {
              requestOptions.extra['retried'] = true;
              final newAccess = await _storage.getAccessToken();
              requestOptions.headers['Authorization'] = 'Bearer $newAccess';
              try {
                final response = await dio.fetch(requestOptions);
                return handler.resolve(response);
              } on DioException catch (retryErr) {
                return handler.next(retryErr);
              }
            }
            if (result == _RefreshResult.rejected) _expire();
          }
          handler.next(error);
        },
      ),
    );
  }

  final Dio dio;
  final SecureTokenStorage _storage;
  void Function()? _onSessionExpired;
  set onExpired(void Function()? handler) => _onSessionExpired = handler;
  Completer<_RefreshResult>? _refreshCompleter;

  void _expire() {
    _storage.clear();
    _onSessionExpired?.call();
  }

  /// Returns an access token that is valid for at least another minute,
  /// refreshing it first when needed. Used for socket handshakes.
  /// Returns null when the session is over (signed out or revoked).
  Future<String?> freshAccessToken() async {
    final token = await _storage.getAccessToken();
    if (token == null || token.isEmpty) return null;
    final exp = _expiry(token);
    if (exp != null && exp.difference(DateTime.now()) > const Duration(seconds: 60)) return token;
    final result = await _refresh();
    if (result == _RefreshResult.rejected) {
      _expire();
      return null;
    }
    // On a transient failure keep the old token; the caller retries later.
    return await _storage.getAccessToken() ?? token;
  }

  static DateTime? _expiry(String jwt) {
    try {
      final parts = jwt.split('.');
      if (parts.length != 3) return null;
      final payload = jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(parts[1])))) as Map<String, dynamic>;
      final exp = payload['exp'];
      return exp is num ? DateTime.fromMillisecondsSinceEpoch(exp.toInt() * 1000) : null;
    } catch (_) {
      return null;
    }
  }

  /// Rotates the refresh token. Concurrent callers share one request.
  /// Only an explicit rejection by the server ends the session; network
  /// problems never sign the user out.
  Future<_RefreshResult> _refresh() async {
    final pending = _refreshCompleter;
    if (pending != null) return pending.future;
    final completer = Completer<_RefreshResult>();
    _refreshCompleter = completer;
    var result = _RefreshResult.unavailable;
    try {
      final refreshToken = await _storage.getRefreshToken();
      if (refreshToken == null || refreshToken.isEmpty) {
        result = _RefreshResult.rejected;
      } else {
        final refreshDio = Dio(BaseOptions(
          baseUrl: AppConfig.apiBaseUrl,
          connectTimeout: const Duration(seconds: 12),
          receiveTimeout: const Duration(seconds: 20),
        ));
        final res = await refreshDio.post<Map<String, dynamic>>(
          '/auth/refresh',
          data: {'refreshToken': refreshToken},
        );
        final data = res.data;
        if (data != null && data['accessToken'] is String && data['refreshToken'] is String) {
          await _storage.updateTokens(
            accessToken: data['accessToken'] as String,
            refreshToken: data['refreshToken'] as String,
          );
          result = _RefreshResult.refreshed;
        }
      }
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      result = (status == 401 || status == 403) ? _RefreshResult.rejected : _RefreshResult.unavailable;
    } catch (_) {
      result = _RefreshResult.unavailable;
    } finally {
      _refreshCompleter = null;
      completer.complete(result);
    }
    return result;
  }

  static ApiException parseError(Object error) {
    if (error is ApiException) return error;
    if (error is DioException) {
      final data = error.response?.data;
      final status = error.response?.statusCode;
      if (data is Map) {
        final msg = data['message'];
        if (msg is List && msg.isNotEmpty) {
          return ApiException(msg.first.toString(), statusCode: status);
        }
        if (msg != null) {
          return ApiException(msg.toString(), statusCode: status);
        }
      }
      switch (error.type) {
        case DioExceptionType.connectionTimeout:
        case DioExceptionType.connectionError:
        case DioExceptionType.sendTimeout:
        case DioExceptionType.receiveTimeout:
          return ApiException('Cannot reach the Vela server. Check your connection and the server address.');
        default:
          break;
      }
      if (status == 429) return ApiException('Too many attempts. Please wait a minute and try again.', statusCode: status);
      if (status != null && status >= 500) return ApiException('The server had a problem. Please try again.', statusCode: status);
      return ApiException(error.message ?? 'Network error', statusCode: status);
    }
    if (error is StateError) return ApiException(error.message);
    return ApiException(error.toString());
  }
}

final apiClientProvider = Provider<ApiClient>((ref) {
  final storage = ref.watch(secureTokenStorageProvider);
  return ApiClient(storage);
});
