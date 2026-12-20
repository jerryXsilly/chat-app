import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../data/auth_repository.dart';
import 'auth_controller.dart';

class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key});

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final _identifierController = TextEditingController();
  final _passwordController = TextEditingController();
  final _otpController = TextEditingController();

  bool _email=false; bool _console=false;
  @override void initState(){super.initState();ref.read(authRepositoryProvider).options().then((options){if(mounted)setState((){_email=options['emailOtp']==true;_console=options['console']==true;});}).catchError((Object _){});}
  bool _useOtpMode = false;
  bool _otpSent = false;
  bool _obscurePassword = true;
  bool _loading = false;
  String? _error;

  @override
  void dispose() {
    _identifierController.dispose();
    _passwordController.dispose();
    _otpController.dispose();
    super.dispose();
  }

  // Only email codes exist (no SMS); a username cannot receive a code.
  String _inferChannel(String identifier) => 'EMAIL';

  bool _looksLikeEmail(String value) => RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(value.trim());

  Future<void> _requestLoginOtp() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    if (!_looksLikeEmail(_identifierController.text)) {
      setState(() => _error = 'Codes are sent by email. Enter the verified email address of your account, or sign in with your password.');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final id = _identifierController.text.trim();
      await ref.read(authRepositoryProvider).requestOtp(
            identifier: id,
            channel: _inferChannel(id),
            purpose: 'LOGIN',
          );
      setState(() => _otpSent = true);
    } catch (e) {
      if(mounted)setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final id = _identifierController.text.trim();
      if (_useOtpMode) {
        final token = await ref.read(authRepositoryProvider).verifyOtp(
              identifier: id,
              channel: _inferChannel(id),
              purpose: 'LOGIN',
              code: _otpController.text.trim(),
            );
        await ref.read(authControllerProvider.notifier).loginWithOtp(
              identifier: id,
              verificationToken: token,
            );
      } else {
        await ref.read(authControllerProvider.notifier).loginWithPassword(
              identifier: id,
              password: _passwordController.text,
            );
      }
    } catch (e) {
      if(mounted)setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Sign In')),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Form(
            key: _formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Welcome back to Vela',
                  style: theme.textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  _email ? 'Use your username or a verified email address.' : 'Use your username and password.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
                  ),
                ),
                const SizedBox(height: 24),
                if(_email) SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(value: false, label: Text('Password')),
                    ButtonSegment(value: true, label: Text('One-Time Code')),
                  ],
                  selected: {_useOtpMode},
                  onSelectionChanged: (s) {
                    setState(() {
                      _useOtpMode = s.first;
                      _error = null;
                    });
                  },
                ),
                const SizedBox(height: 20),
                TextFormField(
                  controller: _identifierController,
                  keyboardType: TextInputType.emailAddress,
                  autocorrect: false,
                  decoration: InputDecoration(
                    labelText: _useOtpMode ? 'Verified email address' : (_email ? 'Username or verified email' : 'Username'),
                    prefixIcon: const Icon(Icons.alternate_email_rounded),
                  ),
                  validator: (v) =>
                      (v == null || v.trim().length < 3) ? 'Enter your username or email' : null,
                ),
                const SizedBox(height: 16),
                if (!_useOtpMode)
                  TextFormField(
                    controller: _passwordController,
                    obscureText: _obscurePassword,
                    decoration: InputDecoration(
                      labelText: 'Password',
                      prefixIcon: const Icon(Icons.lock_outline_rounded),
                      suffixIcon: IconButton(
                        icon: Icon(
                          _obscurePassword
                              ? Icons.visibility_outlined
                              : Icons.visibility_off_outlined,
                        ),
                        onPressed: () =>
                            setState(() => _obscurePassword = !_obscurePassword),
                      ),
                    ),
                    validator: (v) => (v == null || v.length < 8)
                        ? 'Password must be at least 8 characters'
                        : null,
                  )
                else ...[
                  if(_console) const Text('Development codes appear in the server console.'),
                  if (!_otpSent)
                    FilledButton.tonal(
                      onPressed: _loading ? null : _requestLoginOtp,
                      child: const Text('Send 6-Digit Code'),
                    )
                  else
                    TextFormField(
                      controller: _otpController,
                      keyboardType: TextInputType.number,
                      maxLength: 6,
                      decoration: const InputDecoration(
                        labelText: '6-Digit Verification Code',
                        prefixIcon: Icon(Icons.pin_outlined),
                      ),
                      validator: (v) => (v == null || v.trim().length != 6)
                          ? 'Enter the 6-digit code'
                          : null,
                    ),
                ],
                if (_error != null) ...[
                  const SizedBox(height: 14),
                  Text(
                    _error!,
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                ],
                const SizedBox(height: 22),
                if (!_useOtpMode || _otpSent)
                  FilledButton(
                    onPressed: _loading ? null : _submit,
                    child: _loading
                        ? const SizedBox(
                            height: 20,
                            width: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Text('Continue'),
                  ),
                const SizedBox(height: 12),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: () => context.push('/auth/recovery'),
                    child: const Text('Forgot password?'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
