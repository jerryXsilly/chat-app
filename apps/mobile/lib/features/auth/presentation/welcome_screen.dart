import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../../../core/theme/vela_theme.dart';

class WelcomeScreen extends StatelessWidget {
  const WelcomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Spacer(),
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
                'Vela keeps conversations fast and uncluttered while protecting personal media inside a hardware-backed AES-256-GCM Secure Vault.',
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
                title: '1:1 WebRTC Video Calling',
                subtitle: 'Encrypted peer-to-peer calls with reliable NAT traversal.',
              ),
              const SizedBox(height: 14),
              const _FeatureRow(
                icon: Icons.enhanced_encryption_outlined,
                title: 'Zero-Knowledge Secure Vault',
                subtitle: 'Biometric & PIN protected vault isolated from your gallery.',
              ),
              const Spacer(),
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
