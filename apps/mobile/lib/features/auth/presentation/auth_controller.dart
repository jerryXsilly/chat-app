import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/crypto/e2ee_service.dart';
import '../../../core/network/socket_service.dart';
import '../data/auth_models.dart';
import '../data/auth_repository.dart';

class AuthController extends AsyncNotifier<UserModel?> {
  @override
  FutureOr<UserModel?> build() async {
    final user = await ref.read(authRepositoryProvider).restoreSession();
    if (user != null) {
      await _bootstrapRealtimeAndKeys(user);
    }
    return user;
  }

  Future<void> _bootstrapRealtimeAndKeys(UserModel user) async {
    final pubKey = await ref.read(e2eeServiceProvider).ensureIdentityKeyPair();
    if (user.profile.publicIdentityKey != pubKey) {
      await ref.read(authRepositoryProvider).updateProfile(publicIdentityKey: pubKey);
    }
    await ref.read(socketServiceProvider).connect();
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
    required String verificationToken,
    String? email,
    String? phoneE164,
    required String password,
    required String username,
    required String displayName,
  }) async {
    final user = await ref.read(authRepositoryProvider).signup(
          verificationToken: verificationToken,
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

  Future<void> logout() async {
    ref.read(socketServiceProvider).disconnect();
    await ref.read(authRepositoryProvider).logout();
    state = const AsyncData(null);
  }

  Future<void> deleteAccount() async {
    ref.read(socketServiceProvider).disconnect();
    await ref.read(authRepositoryProvider).deleteAccount();
    state = const AsyncData(null);
  }
}

final authControllerProvider =
    AsyncNotifierProvider<AuthController, UserModel?>(AuthController.new);

final themeModeProvider = StateProvider<ThemeMode>((ref) => ThemeMode.system);
