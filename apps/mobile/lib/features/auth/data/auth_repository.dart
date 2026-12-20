import 'dart:convert';
import 'dart:io';
import '../../../core/config/app_config.dart';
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

  Future<Map<String,dynamic>> options() async => (await _client.dio.get<Map<String,dynamic>>('/auth/options')).data!;
  Future<void> rotateCode(String password,String code)async{
 try {await _client.dio.post<void>('/auth/recovery/rotate',data:{'currentPassword':password,'recoveryCode':code});} catch(e){throw ApiClient.parseError(e);} }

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
    String? verificationToken,
    String? recoveryCode,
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
          if(verificationToken!=null)'verificationToken': verificationToken,
          if(recoveryCode!=null)'recoveryCode':recoveryCode,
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
    String? verificationToken,String? username,String? recoveryCode,
    String? newRecoveryCode,
    required String newPassword,
  }) async {
    try {
      await _client.dio.post<void>(
        '/auth/recovery/confirm',
        data: {
          if(verificationToken!=null)'verificationToken': verificationToken,
          if(username!=null)'username': username,
          if(recoveryCode!=null)'recoveryCode':recoveryCode,
          if(newRecoveryCode!=null)'newRecoveryCode':newRecoveryCode,
          'newPassword': newPassword,
        },
      );
    } catch (e) {
      throw ApiClient.parseError(e);
    }
  }

  /// Restores the saved session. While the server is unreachable the last
  /// known profile is used, so opening the app offline does not sign out.
  Future<UserModel?> restoreSession() async {
    final token = await _storage.getAccessToken();
    if (token == null || token.isEmpty) return null;
    try {
      return await fetchMe();
    } on ApiException catch (e) {
      if (e.statusCode == 401 || e.statusCode == 403) {
        await _storage.clear();
        return null;
      }
      if (e.isNetwork || (e.statusCode ?? 0) >= 500) {
        final cached = await _storage.getProfileJson();
        if (cached != null) {
          try {
            return UserModel.fromJson(jsonDecode(cached) as Map<String, dynamic>);
          } catch (_) {
            // Unreadable cache: fall through to signed-out.
          }
        }
      }
      return null;
    }
  }

  Future<UserModel> fetchMe() async {
    try {
      final res = await _client.dio.get<Map<String, dynamic>>('/users/me');
      final user = UserModel.fromJson(res.data!);
      // Only the public profile fields the app needs offline are cached.
      await _storage.saveProfileJson(jsonEncode({
        'id': user.id,
        'isVerified': user.isVerified,
        'profile': {
          'userId': user.profile.userId,
          'username': user.profile.username,
          'displayName': user.profile.displayName,
          'bio': user.profile.bio,
          'avatarObjectKey': user.profile.avatarObjectKey,
          'publicIdentityKey': user.profile.publicIdentityKey,
        },
      }));
      return user;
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
        AppConfig.transferUrl(uploadUrl),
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

  /// Signs out all other devices. Returns how many sessions were ended.
  Future<int> revokeOtherSessions() async {
    try {
      final res = await _client.dio.delete<Map<String, dynamic>>('/auth/sessions');
      return (res.data?['revoked'] as num?)?.toInt() ?? 0;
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

  /// Permanently deletes the account on the server (password required).
  Future<void> deleteAccount(String password) async {
    try {
      await _client.dio.delete<void>('/users/me', data: {'password': password});
    } catch (e) {
      throw ApiClient.parseError(e);
    }
    await _storage.clear();
  }

  /// Publishes a brand-new chat identity key (password required). Used when
  /// the old key is lost and no linked device can transfer it.
  Future<void> resetIdentityKey({required String password, required String publicIdentityKey}) async {
    try {
      await _client.dio.post<void>(
        '/users/me/identity-key/reset',
        data: {'password': password, 'publicIdentityKey': publicIdentityKey},
      );
    } catch (e) {
      throw ApiClient.parseError(e);
    }
  }

  /// Short-lived link to a user's profile photo, or null when there is none.
  Future<String?> avatarUrl(String userId) async {
    try {
      final res = await _client.dio.get<Map<String, dynamic>>('/users/$userId/avatar');
      final url = res.data?['url'] as String?;
      return url == null ? null : AppConfig.transferUrl(url);
    } on DioException catch (e) {
      if (e.response?.statusCode == 404) return null;
      throw ApiClient.parseError(e);
    }
  }

  Future<void> removeAvatar() async {
    try {
      await _client.dio.patch<void>('/users/me', data: {'avatarObjectKey': ''});
    } catch (e) {
      throw ApiClient.parseError(e);
    }
  }
}

final authRepositoryProvider = Provider<AuthRepository>((ref) {
  return AuthRepository(
    ref.watch(apiClientProvider),
    ref.watch(secureTokenStorageProvider),
  );
});
