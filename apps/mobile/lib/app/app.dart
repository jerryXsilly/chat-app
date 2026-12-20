import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/network/socket_service.dart';
import '../core/theme/vela_theme.dart';
import '../features/auth/presentation/auth_controller.dart';
import '../features/calls/presentation/call_controller.dart';
import 'router.dart';

/// Screens a notification tap may open (anything else is ignored).
final _allowedRoute = RegExp(r'^/(call|calls|chat/[0-9a-fA-F-]{36})?$');

class VelaApp extends ConsumerStatefulWidget {
  const VelaApp({super.key});

  @override
  ConsumerState<VelaApp> createState() => _VelaAppState();
}

class _VelaAppState extends ConsumerState<VelaApp> {
  @override
  void initState() {
    super.initState();
    // Android tells us when a notification was tapped while Vela was running.
    PlatformAlertSink.channel.setMethodCallHandler((call) async {
      if (call.method == 'routePending') await _openPendingRoute();
      return null;
    });
  }

  @override
  void dispose() {
    PlatformAlertSink.channel.setMethodCallHandler(null);
    super.dispose();
  }

  Future<void> _openPendingRoute() async {
    if (ref.read(authControllerProvider).valueOrNull == null) return;
    final sink = ref.read(socketServiceProvider).alerts;
    if (sink is! PlatformAlertSink) return;
    final route = await sink.consumeRoute();
    if (route == null || !_allowedRoute.hasMatch(route) || !mounted) return;
    final router = ref.read(routerProvider);
    if (route == '/call') {
      // Only open the call screen for a call that is still ringing or active.
      if (ref.read(callControllerProvider).isActive) router.push('/call');
      return;
    }
    if (route == '/') return;
    router.push(route);
  }

  @override
  Widget build(BuildContext context) {
    final router = ref.watch(routerProvider);
    final themeMode = ref.watch(themeModeProvider);

    ref.listen<CallSessionState>(callControllerProvider, (prev, next) {
      if (prev?.phase != CallPhase.incomingRinging && next.phase == CallPhase.incomingRinging) {
        router.push('/call');
      }
    });
    // Cold start from a notification: open its screen once signed in.
    ref.listen(authControllerProvider, (prev, next) {
      if (prev?.valueOrNull == null && next.valueOrNull != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _openPendingRoute());
      }
    });

    return MaterialApp.router(
      title: 'Vela',
      debugShowCheckedModeBanner: false,
      theme: VelaTheme.light(),
      darkTheme: VelaTheme.dark(),
      themeMode: themeMode,
      routerConfig: router,
    );
  }
}
