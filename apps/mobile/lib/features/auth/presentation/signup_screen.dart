import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../data/auth_repository.dart';
import 'auth_controller.dart';
import 'account_code.dart';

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
  final _confirmController = TextEditingController();

  static const _channel = 'EMAIL';
  bool _email=false; bool _console=false;
  int _step = 2; // 0: contact, 1: otp, 2: profile
  String? _verificationToken;
  bool _loading = false;
  String? _error;

  @override
  void initState(){super.initState();ref.read(authRepositoryProvider).options().then((options){if(mounted)setState((){_email=options['emailOtp']==true;_console=options['console']==true;});}).catchError((Object _){});}
  @override
  void dispose() {
    _contactController.dispose();
    _otpController.dispose();
    _displayNameController.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    _confirmController.dispose();
    super.dispose();
  }

  Future<void> _sendOtp() async {
    final identifier = _contactController.text.trim();
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(identifier)) {
      setState(() => _error = 'Enter a valid email address');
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
      if(mounted)setState(() => _error = e.toString());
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
      if(mounted)setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _completeSignup() async {
    if(_loading)return;
    final displayName = _displayNameController.text.trim();
    final username = _usernameController.text.trim().toLowerCase();
    final password = _passwordController.text;
    if (displayName.isEmpty || displayName.length > 80) {
      setState(() => _error = 'Enter a display name (up to 80 characters).');
      return;
    }
    if (!RegExp(r'^[a-z0-9_]{3,30}$').hasMatch(username)) {
      setState(() => _error = 'Usernames have 3–30 lowercase letters, numbers or _.');
      return;
    }
    if (password.length < 8 || password.length > 128) {
      setState(() => _error = 'Choose a password of 8–128 characters.');
      return;
    }
    if (password != _confirmController.text) {
      setState(() => _error = 'The passwords do not match.');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final code=await showNewAccountCode(context);
      if(code==null || !mounted)return;
      await ref.read(authControllerProvider.notifier).signup(
            verificationToken:_verificationToken,recoveryCode:code,
            password: password,
            username: username,
            displayName: displayName,
          );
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
      appBar: AppBar(title: const Text('Create Account')),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_step == 0) ...[
                Text(
                  'Verify your contact',
                  style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                const Text('Verify your email address with a six-digit code.'),
                const SizedBox(height:16),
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
                Text(_console?'Check the development server console for the code.':'We sent a 6-digit code to ${_contactController.text.trim()}.'),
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
                const Text('Create a username and password. No phone number or email required.'),
                if(_email && _verificationToken==null) TextButton(onPressed:()=>setState(()=>_step=0),child:const Text('Add a verified email instead')),
                if(_verificationToken!=null) const Text('Email verified'),
                const SizedBox(height:16),
                TextField(
                  controller: _displayNameController,
                  decoration: const InputDecoration(labelText: 'Display Name'),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: _usernameController,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: const InputDecoration(
                    labelText: 'Username (lowercase, underscores)',
                    prefixText: '@',
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: _passwordController,
                  obscureText: true,
                  autofillHints: const [AutofillHints.newPassword],
                  decoration: const InputDecoration(labelText: 'Password (8+ chars)'),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: _confirmController,
                  obscureText: true,
                  decoration: const InputDecoration(labelText: 'Repeat password'),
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
