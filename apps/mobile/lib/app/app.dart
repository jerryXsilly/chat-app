import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/theme/vela_theme.dart';
import '../features/auth/presentation/auth_controller.dart';
import '../features/calls/presentation/call_controller.dart';
import 'router.dart';

class VelaApp extends ConsumerWidget {
  const VelaApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final router = ref.watch(routerProvider);
    final themeMode = ref.watch(themeModeProvider);

    ref.listen<CallSessionState>(callControllerProvider, (prev, next) {
      if (prev?.phase != CallPhase.incomingRinging &&
          next.phase == CallPhase.incomingRinging) {
        router.push('/call');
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
