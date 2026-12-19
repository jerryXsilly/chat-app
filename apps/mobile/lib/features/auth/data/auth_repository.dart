import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/network/api_client.dart';
import '../../../core/storage/secure_token_storage.dart';
import 'auth_models.dart';

class AuthRepository {
  AuthRepository(this._client, this._storage);

  final ApiClient _client;
  final SecureTokenStorage _storage;

  String get _platform {
    if (!kIsWeb && Platform.isIOS) return 'IOS';
    if (!kIsWeb && Platform.isAndroid) return 'ANDROID';
    return 'WEB';
  }

  String get _deviceName {
    if (!kIsWeb && Platform.isIOS) return 'iPhone';
    if (!kIsWeb && Platform.isAndroid) return 'Android Device';
    return 'Web Client';
  }

  Future<void> requestOtp({
    required String identifier,
    required String channel,
    required String purpose,
  }) async {
    try {
      await _client.dio.post<void>(
        '/auth/otp/request',
        data: {
          'identifier': identifier.trim(),
          'channel': channel,
          'purpose': purpose,
        },
      );
    } catch (e) {
      throw ApiClient.parseError(e);
    }
  }

  Future<String> verifyOtp({
    required String identifier,
    required String channel,
    required String purpose,
    required String code,
  }) async {
    try {
      final res = await _client.dio.post<Map<String, dynamic>>(
        '/auth/otp/verify',
        data: {
          'identifier': identifier.trim(),
          'channel': channel,
          'purpose': purpose,
          'code': code.trim(),
        },
      );
      return res.data!['verificationToken'] as String;
    } catch (e) {
      throw ApiClient.parseError(e);
    }
  }

  Future<UserModel> signup({
    required String verificationToken,
    String? email,
    String? phoneE164,
    required String password,
    required String username,
    required String displayName,
  }) async {
    try {
      final res = await _client.dio.post<Map<String, dynamic>>(
        '/auth/signup',
        data: {
          'verificationToken': verificationToken,
          if (email != null) 'email': email.trim(),
          if (phoneE164 != null) 'phoneE164': phoneE164.trim(),
          'password': password,
          'username': username.trim().toLowerCase(),
          'displayName': displayName.trim(),
          'deviceName': _deviceName,
          'platform': _platform,
        },
      );
      final data = res.data!;
      await _storage.saveSession(
        accessToken: data['accessToken'] as String,
        refreshToken: data['refreshToken'] as String,
        sessionId: data['sessionId'] as String,
      );
      return UserModel.fromJson(data['user'] as Map<String, dynamic>);
    } catch (e) {
      throw ApiClient.parseError(e);
    }
  }

  Future<UserModel> login({
    required String identifier,
    String? password,
    String? verificationToken,
  }) async {
    try {
      final res = await _client.dio.post<Map<String, dynamic>>(
        '/auth/login',
        data: {
          'identifier': identifier.trim(),
          if (password != null) 'password': password,
          if (verificationToken != null) 'verificationToken': verificationToken,
          'deviceName': _deviceName,
          'platform': _platform,
        },
      );
      final data = res.data!;
      await _storage.saveSession(
        accessToken: data['accessToken'] as String,
        refreshToken: data['refreshToken'] as String,
        sessionId: data['sessionId'] as String,
      );
      return UserModel.fromJson(data['user'] as Map<String, dynamic>);
    } catch (e) {
      throw ApiClient.parseError(e);
    }
  }

  Future<void> confirmRecovery({
    required String verificationToken,
    required String newPassword,
  }) async {
    try {
      await _client.dio.post<void>(
        '/auth/recovery/confirm',
        data: {
          'verificationToken': verificationToken,
          'newPassword': newPassword,
        },
      );
    } catch (e) {
      throw ApiClient.parseError(e);
    }
  }

  Future<UserModel?> restoreSession() async {
    final token = await _storage.getAccessToken();
    if (token == null || token.isEmpty) return null;
    try {
      return await fetchMe();
    } catch (_) {
      await _storage.clear();
      return null;
    }
  }

  Future<UserModel> fetchMe() async {
    try {
      final res = await _client.dio.get<Map<String, dynamic>>('/users/me');
      return UserModel.fromJson(res.data!);
    } catch (e) {
      throw ApiClient.parseError(e);
    }
  }

  Future<UserProfileModel> updateProfile({
    String? username,
    String? displayName,
    String? bio,
    String? avatarObjectKey,
    String? publicIdentityKey,
  }) async {
    try {
      final res = await _client.dio.patch<Map<String, dynamic>>(
        '/users/me',
        data: {
          if (username != null) 'username': username.trim().toLowerCase(),
          if (displayName != null) 'displayName': displayName.trim(),
          if (bio != null) 'bio': bio.trim(),
          if (avatarObjectKey != null) 'avatarObjectKey': avatarObjectKey,
          if (publicIdentityKey != null) 'publicIdentityKey': publicIdentityKey,
        },
      );
      return UserProfileModel.fromJson(res.data!);
    } catch (e) {
      throw ApiClient.parseError(e);
    }
  }

  Future<String> uploadAvatarFile(File file) async {
    try {
      final bytes = await file.readAsBytes();
      final lower = file.path.toLowerCase();
      final mimeType = lower.endsWith('.png')
          ? 'image/png'
          : lower.endsWith('.webp')
              ? 'image/webp'
              : 'image/jpeg';

      final presign = await _client.dio.post<Map<String, dynamic>>(
        '/users/me/avatar-upload-url',
        data: {
          'mimeType': mimeType,
          'sizeBytes': bytes.length,
        },
      );

      final uploadUrl = presign.data!['uploadUrl'] as String;
      final objectKey = presign.data!['objectKey'] as String;

      final uploadDio = Dio();
      await uploadDio.put<void>(
        uploadUrl,
        data: Stream.fromIterable([bytes]),
        options: Options(
          headers: {
            'Content-Type': mimeType,
            'Content-Length': bytes.length,
          },
        ),
      );
      return objectKey;
    } catch (e) {
      throw ApiClient.parseError(e);
    }
  }

  Future<List<UserProfileModel>> searchUsers(String query) async {
    try {
      final res = await _client.dio.get<List<dynamic>>(
        '/users/search',
        queryParameters: {'q': query.trim()},
      );
      return res.data!
          .map((e) => UserProfileModel.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (e) {
      throw ApiClient.parseError(e);
    }
  }

  Future<List<DeviceSessionModel>> listSessions() async {
    try {
      final res = await _client.dio.get<List<dynamic>>('/auth/sessions');
      return res.data!
          .map((e) => DeviceSessionModel.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (e) {
      throw ApiClient.parseError(e);
    }
  }

  Future<void> revokeSession(String sessionId) async {
    try {
      await _client.dio.delete<void>('/auth/sessions/$sessionId');
    } catch (e) {
      throw ApiClient.parseError(e);
    }
  }

  Future<void> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    try {
      await _client.dio.post<void>(
        '/auth/password/change',
        data: {
          'currentPassword': currentPassword,
          'newPassword': newPassword,
        },
      );
    } catch (e) {
      throw ApiClient.parseError(e);
    }
  }

  Future<PrivacySettingsModel> getPrivacySettings() async {
    try {
      final res = await _client.dio.get<Map<String, dynamic>>('/privacy');
      return PrivacySettingsModel.fromJson(res.data!);
    } catch (e) {
      throw ApiClient.parseError(e);
    }
  }

  Future<PrivacySettingsModel> updatePrivacySettings(
    Map<String, dynamic> patch,
  ) async {
    try {
      final res = await _client.dio.patch<Map<String, dynamic>>(
        '/privacy',
        data: patch,
      );
      return PrivacySettingsModel.fromJson(res.data!);
    } catch (e) {
      throw ApiClient.parseError(e);
    }
  }

  Future<List<BlockedUserModel>> listBlockedUsers() async {
    try {
      final res = await _client.dio.get<List<dynamic>>('/blocks');
      return res.data!
          .map((e) => BlockedUserModel.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (e) {
      throw ApiClient.parseError(e);
    }
  }

  Future<void> blockUser(String userId) async {
    try {
      await _client.dio.post<void>('/blocks/$userId');
    } catch (e) {
      throw ApiClient.parseError(e);
    }
  }

  Future<void> unblockUser(String userId) async {
    try {
      await _client.dio.delete<void>('/blocks/$userId');
    } catch (e) {
      throw ApiClient.parseError(e);
    }
  }

  Future<void> reportUser({
    required String userId,
    required String reason,
    String? details,
  }) async {
    try {
      await _client.dio.post<void>(
        '/reports',
        data: {
          'reportedUserId': userId,
          'reason': reason,
          if (details != null && details.isNotEmpty) 'details': details,
        },
      );
    } catch (e) {
      throw ApiClient.parseError(e);
    }
  }

  Future<void> logout() async {
    try {
      await _client.dio.post<void>('/auth/logout');
    } catch (_) {
      // Clear local credentials even if server call fails
    } finally {
      await _storage.clear();
    }
  }

  Future<void> deleteAccount() async {
    try {
      await _client.dio.delete<void>('/users/me');
    } catch (e) {
      throw ApiClient.parseError(e);
    } finally {
      await _storage.clear();
    }
  }
}

final authRepositoryProvider = Provider<AuthRepository>((ref) {
  return AuthRepository(
    ref.watch(apiClientProvider),
    ref.watch(secureTokenStorageProvider),
  );
});
