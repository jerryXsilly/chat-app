import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../core/network/api_client.dart';
import '../data/auth_repository.dart';
import 'account_code.dart';

final _usernamePattern = RegExp(r'^[a-z0-9_]{3,30}$');

class RecoveryScreen extends ConsumerStatefulWidget {
  const RecoveryScreen({super.key});

  @override
  ConsumerState<RecoveryScreen> createState() => _RecoveryScreenState();
}

class _RecoveryScreenState extends ConsumerState<RecoveryScreen> {
  final _identifierController = TextEditingController();
  final _codeController = TextEditingController();
  final _newPasswordController = TextEditingController();
  final _confirmPasswordController = TextEditingController();

  /// Whether this server can send email codes (`/auth/options`).
  bool _emailAvailable = false;
  bool _console = false;
  bool _emailEntered = false;
  bool _otpSent = false;
  bool _loading = false;
  bool _obscure = true;
  String? _error;

  bool get _emailMode => _emailAvailable && _emailEntered;

  @override
  void initState() {
    super.initState();
    ref.read(authRepositoryProvider).options().then((options) {
      if (mounted) {
        setState(() {
          _emailAvailable = options['emailOtp'] == true;
          _console = options['console'] == true;
        });
      }
    }).catchError((Object _) {});
  }

  @override
  void dispose() {
    _identifierController.dispose();
    _codeController.dispose();
    _newPasswordController.dispose();
    _confirmPasswordController.dispose();
    super.dispose();
  }

  void _setError(Object e) {
    if (mounted) setState(() => _error = ApiClient.parseError(e).message);
  }

  Future<void> _sendCode() async {
    final id = _identifierController.text.trim();
    if (!id.contains('@') || id.length < 5) {
      setState(() => _error = 'Enter the verified email address of your account.');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await ref.read(authRepositoryProvider).requestOtp(identifier: id, channel: 'EMAIL', purpose: 'RECOVERY');
      if (mounted) setState(() => _otpSent = true);
    } catch (e) {
      _setError(e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _confirmReset() async {
    final id = _identifierController.text.trim();
    final username = id.toLowerCase().replaceFirst(RegExp(r'^@'), '');
    final code = _emailMode ? _codeController.text.trim() : cleanAccountCode(_codeController.text);
    final pw = _newPasswordController.text;

    String? problem;
    if (!_emailMode && id.contains('@') && !id.startsWith('@')) {
      problem = 'Email recovery is not available on this server. Enter your username and saved recovery code.';
    } else if (!_emailMode && !_usernamePattern.hasMatch(username)) {
      problem = 'Enter your username.';
    } else if (_emailMode ? !RegExp(r'^\d{6}$').hasMatch(code) : !accountCodePattern.hasMatch(code)) {
      problem = _emailMode ? 'Enter the 6-digit code from the email.' : 'The recovery code has 43 characters. Check that it is complete.';
    } else if (pw.length < 8 || pw.length > 128) {
      problem = 'Choose a new password of 8–128 characters.';
    } else if (pw != _confirmPasswordController.text) {
      problem = 'The passwords do not match.';
    }
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }

    setState(() {
      _loading = true;
      _error = null;
    });
    // The used code stops working; the replacement is registered in the same request.
    final replacement = newAccountCode();
    try {
      final repo = ref.read(authRepositoryProvider);
      final token = _emailMode
          ? await repo.verifyOtp(identifier: id, channel: 'EMAIL', purpose: 'RECOVERY', code: code)
          : null;
      await repo.confirmRecovery(
        verificationToken: token,
        username: _emailMode ? null : username,
        recoveryCode: _emailMode ? null : code,
        newRecoveryCode: replacement,
        newPassword: pw,
      );
      if (!mounted) return;
      await showActiveAccountCode(
        context,
        replacement,
        intro: 'Your password was reset and every signed-in device was signed out. '
            'The code you used no longer works. Store this new one-time code somewhere private.',
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Password reset. Sign in with your new password.')),
      );
      context.pop();
    } catch (e) {
      _setError(e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final showCodeEntry = !_emailMode || _otpSent;
    return Scaffold(
      appBar: AppBar(title: const Text('Account Recovery')),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: AutofillGroup(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Reset your password',
                  style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                Text(
                  _emailAvailable
                      ? 'Use your username and the recovery code you saved when you created the account, '
                          'or a verified email address. Resetting signs out all your devices.'
                      : 'Use your username and the recovery code you saved when you created the account. '
                          'Resetting signs out all your devices.',
                ),
                const SizedBox(height: 20),
                TextField(
                  controller: _identifierController,
                  enabled: !_otpSent && !_loading,
                  autocorrect: false,
                  autofillHints: const [AutofillHints.username],
                  onChanged: (value) {
                    final email = value.contains('@') && !value.startsWith('@');
                    if (email != _emailEntered) setState(() => _emailEntered = email);
                  },
                  decoration: InputDecoration(
                    labelText: _emailAvailable ? 'Username or verified email' : 'Username',
                    prefixIcon: const Icon(Icons.alternate_email_rounded),
                  ),
                ),
                const SizedBox(height: 14),
                if (!showCodeEntry)
                  FilledButton(
                    onPressed: _loading ? null : _sendCode,
                    child: Text(_loading ? 'Sending…' : 'Send recovery code'),
                  )
                else ...[
                  if (_emailMode && _console)
                    const Padding(
                      padding: EdgeInsets.only(bottom: 8),
                      child: Text('Development mode: the code is printed in the server console.'),
                    ),
                  TextField(
                    controller: _codeController,
                    enabled: !_loading,
                    autocorrect: false,
                    enableSuggestions: false,
                    keyboardType: _emailMode ? TextInputType.number : TextInputType.visiblePassword,
                    maxLength: _emailMode ? 6 : 60,
                    decoration: InputDecoration(
                      labelText: _emailMode ? 'Code from the email' : 'Saved recovery code (43 characters)',
                      prefixIcon: const Icon(Icons.key_outlined),
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _newPasswordController,
                    enabled: !_loading,
                    obscureText: _obscure,
                    autofillHints: const [AutofillHints.newPassword],
                    decoration: InputDecoration(
                      labelText: 'New password (8+ characters)',
                      prefixIcon: const Icon(Icons.lock_outline_rounded),
                      suffixIcon: IconButton(
                        tooltip: _obscure ? 'Show password' : 'Hide password',
                        icon: Icon(_obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                        onPressed: () => setState(() => _obscure = !_obscure),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: _confirmPasswordController,
                    enabled: !_loading,
                    obscureText: _obscure,
                    decoration: const InputDecoration(
                      labelText: 'Repeat new password',
                      prefixIcon: Icon(Icons.lock_outline_rounded),
                    ),
                    onSubmitted: (_) => _confirmReset(),
                  ),
                  const SizedBox(height: 20),
                  FilledButton(
                    onPressed: _loading ? null : _confirmReset,
                    child: Text(_loading ? 'Resetting…' : 'Reset password'),
                  ),
                  if (_otpSent)
                    TextButton(
                      onPressed: _loading ? null : () => setState(() => _otpSent = false),
                      child: const Text('Use a different email'),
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
      ),
    );
  }
}
