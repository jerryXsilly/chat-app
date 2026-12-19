import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../data/auth_repository.dart';
import 'auth_controller.dart';

class SignupScreen extends ConsumerStatefulWidget {
  const SignupScreen({super.key});

  @override
  ConsumerState<SignupScreen> createState() => _SignupScreenState();
}

class _SignupScreenState extends ConsumerState<SignupScreen> {
  final _contactController = TextEditingController();
  final _otpController = TextEditingController();
  final _displayNameController = TextEditingController();
  final _usernameController = TextEditingController();
  final _passwordController = TextEditingController();

  String _channel = 'EMAIL';
  int _step = 0; // 0: contact, 1: otp, 2: profile
  String? _verificationToken;
  bool _loading = false;
  String? _error;

  @override
  void dispose() {
    _contactController.dispose();
    _otpController.dispose();
    _displayNameController.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _sendOtp() async {
    final identifier = _contactController.text.trim();
    if (identifier.length < 3) {
      setState(() => _error = 'Enter a valid email or phone number');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await ref.read(authRepositoryProvider).requestOtp(
            identifier: identifier,
            channel: _channel,
            purpose: 'SIGNUP',
          );
      setState(() => _step = 1);
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _verifyOtp() async {
    final code = _otpController.text.trim();
    if (code.length != 6) {
      setState(() => _error = 'Enter the 6-digit verification code');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final token = await ref.read(authRepositoryProvider).verifyOtp(
            identifier: _contactController.text.trim(),
            channel: _channel,
            purpose: 'SIGNUP',
            code: code,
          );
      setState(() {
        _verificationToken = token;
        _step = 2;
      });
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _completeSignup() async {
    if (_verificationToken == null) return;
    final displayName = _displayNameController.text.trim();
    final username = _usernameController.text.trim().toLowerCase();
    final password = _passwordController.text;
    if (displayName.isEmpty || username.length < 3 || password.length < 8) {
      setState(() => _error = 'Fill display name, username (3+ chars), and password (8+ chars)');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final identifier = _contactController.text.trim();
      await ref.read(authControllerProvider.notifier).signup(
            verificationToken: _verificationToken!,
            email: _channel == 'EMAIL' ? identifier : null,
            phoneE164: _channel == 'PHONE' ? identifier : null,
            password: password,
            username: username,
            displayName: displayName,
          );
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
      appBar: AppBar(title: const Text('Create Account')),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              LinearProgressIndicator(
                value: (_step + 1) / 3,
                borderRadius: BorderRadius.circular(8),
              ),
              const SizedBox(height: 20),
              if (_step == 0) ...[
                Text(
                  'Verify your contact',
                  style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                const Text('Choose email or phone number to receive a 6-digit OTP.'),
                const SizedBox(height: 20),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'EMAIL', label: Text('Email')),
                    ButtonSegment(value: 'PHONE', label: Text('Phone')),
                  ],
                  selected: {_channel},
                  onSelectionChanged: (s) => setState(() => _channel = s.first),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: _contactController,
                  keyboardType:
                      _channel == 'EMAIL' ? TextInputType.emailAddress : TextInputType.phone,
                  decoration: InputDecoration(
                    labelText: _channel == 'EMAIL' ? 'Email address' : 'Phone (+14155552671)',
                  ),
                ),
                const SizedBox(height: 20),
                FilledButton(
                  onPressed: _loading ? null : _sendOtp,
                  child: const Text('Send Verification Code'),
                ),
              ] else if (_step == 1) ...[
                Text(
                  'Enter verification code',
                  style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                Text('We sent a 6-digit code to ${_contactController.text.trim()}.'),
                const SizedBox(height: 20),
                TextField(
                  controller: _otpController,
                  keyboardType: TextInputType.number,
                  maxLength: 6,
                  decoration: const InputDecoration(labelText: '6-digit OTP'),
                ),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: _loading ? null : _verifyOtp,
                  child: const Text('Verify Code'),
                ),
              ] else ...[
                Text(
                  'Set up your profile',
                  style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: _displayNameController,
                  decoration: const InputDecoration(labelText: 'Display Name'),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: _usernameController,
                  decoration: const InputDecoration(
                    labelText: 'Username (lowercase, underscores)',
                    prefixText: '@',
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: _passwordController,
                  obscureText: true,
                  decoration: const InputDecoration(labelText: 'Password (8+ chars)'),
                ),
                const SizedBox(height: 20),
                FilledButton(
                  onPressed: _loading ? null : _completeSignup,
                  child: const Text('Finish & Enter Vela'),
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 16),
                Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
