import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../features/auth/presentation/auth_controller.dart';
import '../features/auth/presentation/login_screen.dart';
import '../features/auth/presentation/recovery_screen.dart';
import '../features/auth/presentation/signup_screen.dart';
import '../features/auth/presentation/welcome_screen.dart';
import '../features/calls/presentation/calls_history_screen.dart';
import '../features/calls/presentation/video_call_screen.dart';
import '../features/chat/presentation/chat_thread_screen.dart';
import '../features/home/presentation/main_shell_screen.dart';
import '../features/settings/presentation/blocked_users_screen.dart';
import '../features/settings/presentation/edit_profile_screen.dart';
import '../features/settings/presentation/privacy_settings_screen.dart';
import '../features/settings/presentation/sessions_screen.dart';
import '../features/settings/presentation/settings_screen.dart';
import '../features/users/presentation/user_search_screen.dart';

/// The router is created once. Auth changes only re-run the redirect (via
/// [refreshListenable]); rebuilding the router on every profile update would
/// throw away the navigation stack.
final routerProvider = Provider<GoRouter>((ref) {
  final authChanges = ValueNotifier<int>(0);
  ref.listen(authControllerProvider, (prev, next) {
    final signedInChanged = (prev?.valueOrNull == null) != (next.valueOrNull == null);
    if (signedInChanged || prev?.isLoading != next.isLoading) authChanges.value++;
  });
  ref.onDispose(authChanges.dispose);

  final router = GoRouter(
    initialLocation: '/welcome',
    refreshListenable: authChanges,
    redirect: (BuildContext context, GoRouterState state) {
      final authState = ref.read(authControllerProvider);
      if (authState.isLoading) return null;
      final isLoggedIn = authState.valueOrNull != null;
      final location = state.matchedLocation;
      final inAuthFlow = location == '/welcome' || location.startsWith('/auth');

      if (!isLoggedIn && !inAuthFlow) {
        return '/welcome';
      }
      if (isLoggedIn && inAuthFlow) {
        return '/';
      }
      return null;
    },
    routes: [
      GoRoute(
        path: '/welcome',
        builder: (_, __) => const WelcomeScreen(),
      ),
      GoRoute(
        path: '/auth/login',
        builder: (_, __) => const LoginScreen(),
      ),
      GoRoute(
        path: '/auth/signup',
        builder: (_, __) => const SignupScreen(),
      ),
      GoRoute(
        path: '/auth/recovery',
        builder: (_, __) => const RecoveryScreen(),
      ),
      GoRoute(
        path: '/',
        builder: (_, __) => const MainShellScreen(settingsChild: SettingsScreen()),
      ),
      GoRoute(
        path: '/users/search',
        builder: (_, __) => const UserSearchScreen(),
      ),
      GoRoute(
        path: '/chat/:id',
        builder: (_, state) => ChatThreadScreen(
          conversationId: state.pathParameters['id']!,
        ),
      ),
      GoRoute(
        path: '/call',
        builder: (_, __) => const VideoCallScreen(),
      ),
      GoRoute(
        path: '/calls',
        builder: (_, __) => const CallsHistoryScreen(),
      ),
      GoRoute(
        path: '/settings/edit-profile',
        builder: (_, __) => const EditProfileScreen(),
      ),
      GoRoute(
        path: '/settings/sessions',
        builder: (_, __) => const SessionsScreen(),
      ),
      GoRoute(
        path: '/settings/privacy',
        builder: (_, __) => const PrivacySettingsScreen(),
      ),
      GoRoute(
        path: '/settings/blocked',
        builder: (_, __) => const BlockedUsersScreen(),
      ),
    ],
  );
  ref.onDispose(router.dispose);
  return router;
});
