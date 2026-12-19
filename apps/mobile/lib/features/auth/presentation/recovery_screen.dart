import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../data/auth_repository.dart';

class RecoveryScreen extends ConsumerStatefulWidget {
  const RecoveryScreen({super.key});

  @override
  ConsumerState<RecoveryScreen> createState() => _RecoveryScreenState();
}

class _RecoveryScreenState extends ConsumerState<RecoveryScreen> {
  final _identifierController = TextEditingController();
  final _otpController = TextEditingController();
  final _newPasswordController = TextEditingController();

  bool _otpSent = false;
  bool _loading = false;
  String? _error;

  @override
  void dispose() {
    _identifierController.dispose();
    _otpController.dispose();
    _newPasswordController.dispose();
    super.dispose();
  }

  String _channel(String id) => id.contains('@') ? 'EMAIL' : 'PHONE';

  Future<void> _sendCode() async {
    final id = _identifierController.text.trim();
    if (id.length < 3) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await ref.read(authRepositoryProvider).requestOtp(
            identifier: id,
            channel: _channel(id),
            purpose: 'RECOVERY',
          );
      setState(() => _otpSent = true);
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _confirmReset() async {
    final id = _identifierController.text.trim();
    final code = _otpController.text.trim();
    final pw = _newPasswordController.text;
    if (code.length != 6 || pw.length < 8) {
      setState(() => _error = 'Enter 6-digit OTP and password (8+ chars)');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final repo = ref.read(authRepositoryProvider);
      final token = await repo.verifyOtp(
        identifier: id,
        channel: _channel(id),
        purpose: 'RECOVERY',
        code: code,
      );
      await repo.confirmRecovery(
        verificationToken: token,
        newPassword: pw,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Password reset. Please sign in again.')),
        );
        context.pop();
      }
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Account Recovery')),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Reset your password',
                style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              const Text(
                'Recovering your password automatically revokes all active device sessions.',
              ),
              const SizedBox(height: 20),
              TextField(
                controller: _identifierController,
                decoration: const InputDecoration(labelText: 'Email or Phone (+E.164)'),
              ),
              const SizedBox(height: 14),
              if (!_otpSent)
                FilledButton(
                  onPressed: _loading ? null : _sendCode,
                  child: const Text('Send Recovery Code'),
                )
              else ...[
                TextField(
                  controller: _otpController,
                  keyboardType: TextInputType.number,
                  maxLength: 6,
                  decoration: const InputDecoration(labelText: '6-Digit Recovery Code'),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: _newPasswordController,
                  obscureText: true,
                  decoration: const InputDecoration(labelText: 'New Password (8+ chars)'),
                ),
                const SizedBox(height: 20),
                FilledButton(
                  onPressed: _loading ? null : _confirmReset,
                  child: const Text('Reset Password'),
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 14),
                Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
