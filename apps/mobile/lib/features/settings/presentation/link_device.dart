import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/crypto/e2ee_service.dart';
import '../../../core/network/api_client.dart';
import '../../../core/theme/vela_theme.dart';
import '../../auth/presentation/auth_controller.dart';
import '../../chat/presentation/chat_controller.dart';

void _toast(BuildContext context, String text) {
  if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
}

/// Settings → Link chat keys.
///
/// * On a device that holds the chat key: create a one-time linking code.
/// * On a new device: enter the code from the original device, or — when no
///   device has the key anymore — start new chat keys (password required).
Future<void> linkDevice(BuildContext context, WidgetRef ref) async {
  final crypto = ref.read(e2eeServiceProvider);
  if (crypto.ready) {
    await _showLinkCode(context, ref);
  } else {
    await _acceptLinkCode(context, ref);
  }
}

Future<void> _showLinkCode(BuildContext context, WidgetRef ref) async {
  try {
    final link = await ref.read(e2eeServiceProvider).createLink();
    await ref.read(apiClientProvider).dio.post<void>('/users/me/chat-link', data: {'envelope': link.envelope});
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Link your other device'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'On your other device, sign in and open Settings → Link chat keys, then enter this code. '
                'Keep it private: it unlocks all your messages. Creating a new code replaces this one.',
              ),
              const SizedBox(height: 12),
              SelectableText(link.code, style: const TextStyle(fontFamily: 'monospace')),
            ],
          ),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Done'))],
      ),
    );
  } catch (e) {
    _toast(context, 'Unable to create a linking code. ${ApiClient.parseError(e).message}');
  }
}

enum _LinkChoice { link, reset }

Future<void> _acceptLinkCode(BuildContext context, WidgetRef ref) async {
  final codeCtrl = TextEditingController();
  final choice = await showDialog<_LinkChoice>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Link chat keys'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'This device does not have your chat key yet. On your original device open '
              'Settings → Link chat keys and enter the code it shows.',
            ),
            const SizedBox(height: 8),
            TextField(
              controller: codeCtrl,
              autocorrect: false,
              enableSuggestions: false,
              obscureText: true,
              decoration: const InputDecoration(labelText: 'Private linking code'),
            ),
            const SizedBox(height: 16),
            Text(
              'Lost your only device? You can start new chat keys instead. Older messages will stay unreadable.',
              style: Theme.of(ctx).textTheme.bodySmall,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, _LinkChoice.reset),
          child: const Text('Start new keys', style: TextStyle(color: VelaColors.danger)),
        ),
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(ctx, _LinkChoice.link), child: const Text('Link')),
      ],
    ),
  );
  final code = codeCtrl.text.trim();
  codeCtrl.dispose();
  if (!context.mounted || choice == null) return;
  if (choice == _LinkChoice.reset) {
    await resetChatKeys(context, ref);
    return;
  }
  if (code.isEmpty) {
    _toast(context, 'Enter the linking code from your other device.');
    return;
  }

  final String? envelope;
  try {
    final result = await ref.read(apiClientProvider).dio.get<Map<String, dynamic>>('/users/me/chat-link');
    envelope = result.data?['chatEnvelope'] as String?;
  } catch (e) {
    _toast(context, 'Unable to link. ${ApiClient.parseError(e).message}');
    return;
  }
  if (envelope == null || envelope.isEmpty) {
    _toast(context, 'No linking code is waiting. Create one on your original device first.');
    return;
  }
  try {
    await ref.read(e2eeServiceProvider).acceptLink(code, envelope);
  } catch (_) {
    _toast(context, 'That code does not match. Use the latest code from your other device.');
    return;
  }
  ref.invalidate(conversationsProvider);
  ref.invalidate(chatThreadProvider);
  _toast(context, 'Chat keys linked.');
}

/// Replaces the account's chat identity key. Messages encrypted to the old key
/// cannot be read afterwards; contacts are told the key changed.
Future<void> resetChatKeys(BuildContext context, WidgetRef ref) async {
  final passwordCtrl = TextEditingController();
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Start new chat keys?'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Use this only if no device has your chat key anymore.\n\n'
            '• Messages encrypted to your old key cannot be read again.\n'
            '• Your other signed-in devices are signed out.\n'
            '• Your contacts will see that your security key changed.',
          ),
          const SizedBox(height: 12),
          TextField(
            controller: passwordCtrl,
            obscureText: true,
            autofocus: true,
            decoration: const InputDecoration(labelText: 'Account password'),
          ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: VelaColors.danger),
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Start new keys'),
        ),
      ],
    ),
  );
  final password = passwordCtrl.text;
  passwordCtrl.dispose();
  if (confirmed != true || !context.mounted) return;
  if (password.isEmpty) {
    _toast(context, 'Enter your password to continue.');
    return;
  }
  try {
    await ref.read(authControllerProvider.notifier).resetChatKeys(password);
    ref.invalidate(conversationsProvider);
    ref.invalidate(chatThreadProvider);
    _toast(context, 'New chat keys are ready.');
  } catch (e) {
    _toast(context, 'Keys not changed. ${ApiClient.parseError(e).message}');
  }
}
