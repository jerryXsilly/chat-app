import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/network/socket_service.dart';
import '../../calls/presentation/calls_history_screen.dart';
import '../../chat/presentation/chat_controller.dart';
import '../../chat/presentation/chats_list_screen.dart';
import '../../vault/presentation/vault_controller.dart';
import '../../vault/presentation/vault_tab_screen.dart';

class MainShellScreen extends ConsumerStatefulWidget {
  const MainShellScreen({super.key, required this.settingsChild});

  final Widget settingsChild;

  @override
  ConsumerState<MainShellScreen> createState() => _MainShellScreenState();
}

class _MainShellScreenState extends ConsumerState<MainShellScreen> with WidgetsBindingObserver {
  int _selectedIndex = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(socketServiceProvider).alerts.requestPermission();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      final socket = ref.read(socketServiceProvider);
      // Reconnect immediately (the backoff timer may be minutes away) and drop
      // notifications that the user is now looking at in the app.
      socket.resume();
      socket.alerts.clear();
    }
  }

  void _select(int idx) {
    final vault = ref.read(vaultControllerProvider);
    if (_selectedIndex == 2 && idx != 2 && vault.metadata?.autoLockSeconds == 0) {
      ref.read(vaultControllerProvider.notifier).lockVault();
    }
    setState(() => _selectedIndex = idx);
  }

  @override
  Widget build(BuildContext context) {
    final pages = <Widget>[
      const ChatsListScreen(),
      const CallsHistoryScreen(),
      const VaultTabScreen(),
      widget.settingsChild,
    ];
    final online = ref.watch(socketConnectedProvider).valueOrNull ?? true;
    final showBanner = !online && ref.watch(socketServiceProvider).isActive;
    final unread = ref.watch(unreadTotalProvider);
    final stack = IndexedStack(index: _selectedIndex, children: pages);

    return Scaffold(
      body: Column(
        children: [
          if (showBanner) const _ConnectionBanner(),
          Expanded(
            // The banner already covers the status bar area.
            child: showBanner
                ? MediaQuery.removePadding(context: context, removeTop: true, child: stack)
                : stack,
          ),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _selectedIndex,
        onDestinationSelected: _select,
        destinations: [
          NavigationDestination(
            icon: Badge(
              isLabelVisible: unread > 0,
              label: Text(unread > 99 ? '99+' : '$unread'),
              child: const Icon(Icons.chat_bubble_outline_rounded),
            ),
            selectedIcon: Badge(
              isLabelVisible: unread > 0,
              label: Text(unread > 99 ? '99+' : '$unread'),
              child: const Icon(Icons.chat_bubble_rounded),
            ),
            label: 'Chats',
            tooltip: unread > 0 ? 'Chats, $unread unread' : 'Chats',
          ),
          const NavigationDestination(
            icon: Icon(Icons.videocam_outlined),
            selectedIcon: Icon(Icons.videocam_rounded),
            label: 'Calls',
          ),
          const NavigationDestination(
            icon: Icon(Icons.shield_outlined),
            selectedIcon: Icon(Icons.shield_rounded),
            label: 'Vault',
          ),
          const NavigationDestination(
            icon: Icon(Icons.settings_outlined),
            selectedIcon: Icon(Icons.settings_rounded),
            label: 'Settings',
          ),
        ],
      ),
    );
  }
}

/// Shown while the realtime connection is down; messages are still sent over
/// HTTPS and the socket reconnects automatically.
class _ConnectionBanner extends ConsumerWidget {
  const _ConnectionBanner();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.secondaryContainer,
      child: SafeArea(
        bottom: false,
        child: Semantics(
          liveRegion: true,
          child: InkWell(
            onTap: () => ref.read(socketServiceProvider).resume(),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Row(
                children: [
                  SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2, color: scheme.onSecondaryContainer),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'Connecting to Vela… tap to retry now',
                      style: TextStyle(color: scheme.onSecondaryContainer),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
