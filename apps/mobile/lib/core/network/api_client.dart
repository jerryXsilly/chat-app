import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../config/app_config.dart';
import '../storage/secure_token_storage.dart';

class ApiException implements Exception {
  ApiException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() => message;
}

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
          final isAuthRefresh = requestOptions.path.contains('/auth/refresh');

          if (status == 401 && !alreadyRetried && !isAuthRefresh) {
            final refreshed = await _tryRefreshTokens();
            if (refreshed) {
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
            await _storage.clear();
            _onSessionExpired?.call();
          }
          handler.next(error);
        },
      ),
    );
  }

  final Dio dio;
  final SecureTokenStorage _storage;
  final void Function()? _onSessionExpired;
  Completer<bool>? _refreshCompleter;

  Future<bool> _tryRefreshTokens() async {
    if (_refreshCompleter != null) {
      return _refreshCompleter!.future;
    }
    _refreshCompleter = Completer<bool>();
    try {
      final refreshToken = await _storage.getRefreshToken();
      if (refreshToken == null || refreshToken.isEmpty) {
        _refreshCompleter!.complete(false);
        return false;
      }

      final refreshDio = Dio(BaseOptions(baseUrl: AppConfig.apiBaseUrl));
      final res = await refreshDio.post<Map<String, dynamic>>(
        '/auth/refresh',
        data: {'refreshToken': refreshToken},
      );
      final data = res.data;
      if (data == null ||
          data['accessToken'] == null ||
          data['refreshToken'] == null) {
        _refreshCompleter!.complete(false);
        return false;
      }
      await _storage.updateTokens(
        accessToken: data['accessToken'] as String,
        refreshToken: data['refreshToken'] as String,
      );
      _refreshCompleter!.complete(true);
      return true;
    } catch (_) {
      _refreshCompleter!.complete(false);
      return false;
    } finally {
      _refreshCompleter = null;
    }
  }

  static ApiException parseError(Object error) {
    if (error is DioException) {
      final data = error.response?.data;
      if (data is Map<String, dynamic>) {
        final msg = data['message'];
        if (msg is List && msg.isNotEmpty) {
          return ApiException(msg.first.toString(), statusCode: error.response?.statusCode);
        }
        if (msg != null) {
          return ApiException(msg.toString(), statusCode: error.response?.statusCode);
        }
      }
      if (error.type == DioExceptionType.connectionTimeout ||
          error.type == DioExceptionType.connectionError) {
        return ApiException('Cannot reach Vela server. Check your connection.');
      }
      return ApiException(error.message ?? 'Network error');
    }
    return ApiException(error.toString());
  }
}

final apiClientProvider = Provider<ApiClient>((ref) {
  final storage = ref.watch(secureTokenStorageProvider);
  return ApiClient(storage);
});
