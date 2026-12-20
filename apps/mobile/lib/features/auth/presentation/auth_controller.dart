import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/crypto/e2ee_service.dart';
import '../../../core/network/socket_service.dart';
import '../../../core/network/api_client.dart';
import '../../../core/platform/background_connection.dart';
import '../../../core/storage/secure_token_storage.dart';
import '../../../core/widgets/user_avatar.dart';
import '../../media/data/media_repository.dart';
import '../data/auth_models.dart';
import '../data/auth_repository.dart';

class AuthController extends AsyncNotifier<UserModel?> {
  @override
  FutureOr<UserModel?> build() async {
    final api = ref.read(apiClientProvider);
    final socket = ref.read(socketServiceProvider);
    final storage = ref.read(secureTokenStorageProvider);
    // Session ended elsewhere (revoked, password reset, refresh rejected).
    void expire() {
      if (state.valueOrNull == null && !state.isLoading) return;
      socket.disconnect();
      socket.alerts.clear();
      ref.read(backgroundConnectionProvider).stop();
      storage.clear();
      _clearPrivateCaches();
      state = const AsyncData(null);
    }

    api.onExpired = expire;
    socket.onRevoked = expire;
    // Decrypted attachments from an earlier run are not needed any more.
    unawaited(ref.read(mediaRepositoryProvider).purgeDecryptedCache());
    final user = await ref.read(authRepositoryProvider).restoreSession();
    if (user != null) {
      await _bootstrapRealtimeAndKeys(user);
    }
    return user;
  }

  void _clearPrivateCaches() {
    unawaited(ref.read(mediaRepositoryProvider).purgeDecryptedCache());
    ref.invalidate(avatarBytesProvider);
  }

  Future<void> _bootstrapRealtimeAndKeys(UserModel user) async {
    final pubKey = await ref.read(e2eeServiceProvider).bindAccount(user.id, user.profile.publicIdentityKey);
    if (pubKey != null && user.profile.publicIdentityKey != pubKey) {
      try {
        await ref.read(authRepositoryProvider).updateProfile(publicIdentityKey: pubKey);
      } catch (_) {
        // Offline: the key is published on the next start.
      }
    }
    await ref.read(socketServiceProvider).connect();
    await ref.read(backgroundConnectionProvider).applySavedPreference();
  }

  Future<void> loginWithPassword({
    required String identifier,
    required String password,
  }) async {
    final user = await ref.read(authRepositoryProvider).login(
          identifier: identifier,
          password: password,
        );
    await _bootstrapRealtimeAndKeys(user);
    state = AsyncData(user);
  }

  Future<void> loginWithOtp({
    required String identifier,
    required String verificationToken,
  }) async {
    final user = await ref.read(authRepositoryProvider).login(
          identifier: identifier,
          verificationToken: verificationToken,
        );
    await _bootstrapRealtimeAndKeys(user);
    state = AsyncData(user);
  }

  Future<void> signup({
    String? verificationToken,
    String? recoveryCode,
    String? email,
    String? phoneE164,
    required String password,
    required String username,
    required String displayName,
  }) async {
    final user = await ref.read(authRepositoryProvider).signup(
          verificationToken: verificationToken,
          recoveryCode: recoveryCode,
          email: email,
          phoneE164: phoneE164,
          password: password,
          username: username,
          displayName: displayName,
        );
    await _bootstrapRealtimeAndKeys(user);
    state = AsyncData(user);
  }

  Future<void> refreshProfile() async {
    final user = await ref.read(authRepositoryProvider).fetchMe();
    state = AsyncData(user);
  }

  Future<void> _signOutLocally() async {
    final socket = ref.read(socketServiceProvider);
    socket.disconnect();
    await socket.alerts.clear();
    await ref.read(backgroundConnectionProvider).stop();
    _clearPrivateCaches();
  }

  Future<void> logout() async {
    await _signOutLocally();
    await ref.read(authRepositoryProvider).logout();
    state = const AsyncData(null);
  }

  /// Deletes the account permanently. Throws (and keeps the user signed in)
  /// when the password is wrong or the server is unreachable.
  Future<void> deleteAccount(String password) async {
    await ref.read(authRepositoryProvider).deleteAccount(password);
    await _signOutLocally();
    state = const AsyncData(null);
  }

  /// Starts a new chat identity on this device when the old key is lost.
  Future<void> resetChatKeys(String password) async {
    final user = state.valueOrNull;
    if (user == null) return;
    final e2ee = ref.read(e2eeServiceProvider);
    final candidate = await e2ee.prepareReset();
    await ref.read(authRepositoryProvider).resetIdentityKey(password: password, publicIdentityKey: candidate);
    await e2ee.commitReset();
    await refreshProfile();
  }
}

final authControllerProvider =
    AsyncNotifierProvider<AuthController, UserModel?>(AuthController.new);

final themeModeProvider = StateProvider<ThemeMode>((ref) => ThemeMode.system);
