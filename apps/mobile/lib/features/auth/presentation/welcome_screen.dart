import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import '../../../core/theme/vela_theme.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/config/app_config.dart';
import '../../../core/network/api_client.dart';
import '../../../core/storage/secure_token_storage.dart';

class WelcomeScreen extends ConsumerWidget {
  const WelcomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const _ServerButton(),
              Container(
                width: 72,
                height: 72,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: VelaColors.primarySoft,
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(
                    color: theme.colorScheme.primary.withValues(alpha: 0.3),
                  ),
                ),
                child: Icon(
                  Icons.shield_moon_rounded,
                  size: 38,
                  color: theme.colorScheme.primary,
                ),
              ),
              const SizedBox(height: 24),
              Text(
                'Private messaging,\ncrystal-clear calls,\nand an encrypted vault.',
                style: theme.textTheme.headlineMedium?.copyWith(
                  fontWeight: FontWeight.w800,
                  height: 1.18,
                  letterSpacing: -0.6,
                ),
              ),
              const SizedBox(height: 14),
              Text(
                'Share messages and media directly with people you trust. Keep private photos and videos in a separate locked vault.',
                style: theme.textTheme.bodyLarge?.copyWith(
                  color: theme.textTheme.bodySmall?.color?.withValues(alpha: 0.75),
                  height: 1.45,
                ),
              ),
              const SizedBox(height: 28),
              const _FeatureRow(
                icon: Icons.lock_outline_rounded,
                title: 'End-to-End Privacy',
                subtitle: 'Your keys stay on your device, never on our servers.',
              ),
              const SizedBox(height: 14),
              const _FeatureRow(
                icon: Icons.videocam_outlined,
                title: '1:1 Voice & Video Calls',
                subtitle: 'Peer-to-peer calls encrypted with DTLS-SRTP.',
              ),
              const SizedBox(height: 14),
              const _FeatureRow(
                icon: Icons.enhanced_encryption_outlined,
                title: 'Zero-Knowledge Secure Vault',
                subtitle: 'Biometric & PIN protected vault isolated from your gallery.',
              ),
              const SizedBox(height:22),
              FilledButton(
                onPressed: () => context.push('/auth/signup'),
                child: const Text('Create Account'),
              ),
              const SizedBox(height: 12),
              OutlinedButton(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(52),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                onPressed: () => context.push('/auth/login'),
                child: const Text('Sign In'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Lets a phone point the app at the Vela backend running on a PC.
class _ServerButton extends ConsumerStatefulWidget {
  const _ServerButton();

  @override
  ConsumerState<_ServerButton> createState() => _ServerButtonState();
}

class _ServerButtonState extends ConsumerState<_ServerButton> {
  Future<void> _edit() async {
    final ctrl = TextEditingController(text: Uri.parse(AppConfig.apiBaseUrl).origin);
    String? error;
    var busy = false;
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) {
          Future<void> connect() async {
            update(() {
              busy = true;
              error = null;
            });
            try {
              await AppConfig.setServer(ctrl.text);
              // Sessions belong to a server; start clean on the new one.
              await ref.read(secureTokenStorageProvider).clear();
              ref.read(apiClientProvider).dio.options.baseUrl = AppConfig.apiBaseUrl;
              if (ctx.mounted) Navigator.pop(ctx);
              if (mounted) {
                setState(() {});
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Connected to Vela')));
              }
            } on FormatException catch (e) {
              if (ctx.mounted) {
                update(() {
                  busy = false;
                  error = e.message;
                });
              }
            } catch (_) {
              if (ctx.mounted) {
                update(() {
                  busy = false;
                  error = 'Could not reach a Vela server at that address. Check that the PC server is running, '
                      'the phone is on the same Wi-Fi, and the firewall allows port 3000.';
                });
              }
            }
          }

          return AlertDialog(
            title: const Text('Connect to Vela'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Enter the address shown by Start-Vela on your PC.'),
                  const SizedBox(height: 8),
                  Text(
                    'Wi-Fi: http://<PC address>:3000\nUSB (adb reverse): http://127.0.0.1:3000\nEmulator: http://10.0.2.2:3000\n'
                    'Use plain HTTP only on a trusted home network.',
                    style: Theme.of(ctx).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: ctrl,
                    keyboardType: TextInputType.url,
                    autocorrect: false,
                    enabled: !busy,
                    onSubmitted: (_) => busy ? null : connect(),
                    decoration: InputDecoration(labelText: 'Server address', errorText: error, errorMaxLines: 4),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: busy ? null : () => Navigator.pop(ctx), child: const Text('Cancel')),
              FilledButton(onPressed: busy ? null : connect, child: Text(busy ? 'Checking…' : 'Connect')),
            ],
          );
        },
      ),
    );
    ctrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final origin = Uri.parse(AppConfig.apiBaseUrl).origin;
    return Row(
      children: [
        Expanded(
          child: Text(
            'Server: $origin',
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
        TextButton.icon(
          icon: const Icon(Icons.dns_outlined),
          label: const Text('Server'),
          onPressed: _edit,
        ),
      ],
    );
  }
}

class _FeatureRow extends StatelessWidget {
  const _FeatureRow({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  final IconData icon;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Container(
          width: 42,
          height: 42,
          decoration: BoxDecoration(
            color: VelaColors.primarySoft,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Icon(icon, color: theme.colorScheme.primary, size: 22),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(
                subtitle,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.68),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
