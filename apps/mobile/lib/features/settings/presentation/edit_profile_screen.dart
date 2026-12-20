import 'dart:io';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import '../../../core/network/api_client.dart';
import '../../../core/widgets/user_avatar.dart';
import '../../auth/data/auth_repository.dart';
import '../../auth/presentation/auth_controller.dart';

final _usernamePattern = RegExp(r'^[a-z0-9_]{3,30}$');

class EditProfileScreen extends ConsumerStatefulWidget {
  const EditProfileScreen({super.key});

  @override
  ConsumerState<EditProfileScreen> createState() => _EditProfileScreenState();
}

class _EditProfileScreenState extends ConsumerState<EditProfileScreen> {
  final _formKey = GlobalKey<FormState>();
  final _displayNameController = TextEditingController();
  final _usernameController = TextEditingController();
  final _bioController = TextEditingController();

  File? _pickedAvatar;
  bool _removeAvatar = false;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final user = ref.read(authControllerProvider).valueOrNull;
    if (user != null) {
      _displayNameController.text = user.profile.displayName;
      _usernameController.text = user.profile.username;
      _bioController.text = user.profile.bio ?? '';
    }
  }

  @override
  void dispose() {
    _displayNameController.dispose();
    _usernameController.dispose();
    _bioController.dispose();
    super.dispose();
  }

  Future<void> _pickAvatar(ImageSource source) async {
    try {
      final picked = await ImagePicker().pickImage(source: source, imageQuality: 85, maxWidth: 800, maxHeight: 800);
      if (picked != null && mounted) {
        setState(() {
          _pickedAvatar = File(picked.path);
          _removeAvatar = false;
        });
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Vela could not open the camera or gallery. Check the app permissions.')),
        );
      }
    }
  }

  void _avatarMenu(bool hasPhoto) {
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Choose from gallery'),
              onTap: () {
                Navigator.pop(ctx);
                _pickAvatar(ImageSource.gallery);
              },
            ),
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('Take a photo'),
              onTap: () {
                Navigator.pop(ctx);
                _pickAvatar(ImageSource.camera);
              },
            ),
            if (hasPhoto)
              ListTile(
                leading: const Icon(Icons.delete_outline_rounded),
                title: const Text('Remove photo'),
                onTap: () {
                  Navigator.pop(ctx);
                  setState(() {
                    _pickedAvatar = null;
                    _removeAvatar = true;
                  });
                },
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _save() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final repo = ref.read(authRepositoryProvider);
      String? avatarKey;
      if (_pickedAvatar != null) {
        avatarKey = await repo.uploadAvatarFile(_pickedAvatar!);
      } else if (_removeAvatar) {
        avatarKey = '';
      }
      await repo.updateProfile(
        displayName: _displayNameController.text.trim(),
        username: _usernameController.text.trim(),
        bio: _bioController.text.trim(),
        avatarObjectKey: avatarKey,
      );
      await ref.read(authControllerProvider.notifier).refreshProfile();
      if (mounted) context.pop();
    } catch (e) {
      if (mounted) setState(() => _error = ApiClient.parseError(e).message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(authControllerProvider).valueOrNull;
    final existingKey = _removeAvatar ? null : user?.profile.avatarObjectKey;
    final hasPhoto = _pickedAvatar != null || (existingKey?.isNotEmpty ?? false);

    return Scaffold(
      appBar: AppBar(title: const Text('Edit profile')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Stack(
                  children: [
                    if (_pickedAvatar != null)
                      CircleAvatar(radius: 46, backgroundImage: FileImage(_pickedAvatar!))
                    else if (user != null)
                      UserAvatar(userId: user.id, name: user.profile.displayName, objectKey: existingKey, radius: 46)
                    else
                      const CircleAvatar(radius: 46, child: Icon(Icons.person, size: 42)),
                    Positioned(
                      right: 0,
                      bottom: 0,
                      child: IconButton.filled(
                        tooltip: 'Change profile photo',
                        onPressed: _saving ? null : () => _avatarMenu(hasPhoto),
                        icon: const Icon(Icons.camera_alt_outlined, size: 18),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Your profile photo and name are visible to people who find or chat with you. '
                'They are stored on your Vela server without end-to-end encryption.',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 24),
              TextFormField(
                controller: _displayNameController,
                maxLength: 80,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(labelText: 'Display name'),
                validator: (v) => (v ?? '').trim().isEmpty ? 'Enter a display name' : null,
              ),
              const SizedBox(height: 8),
              TextFormField(
                controller: _usernameController,
                maxLength: 30,
                autocorrect: false,
                decoration: const InputDecoration(
                  labelText: 'Username',
                  prefixText: '@',
                  helperText: '3–30 lowercase letters, numbers or _',
                ),
                validator: (v) => _usernamePattern.hasMatch((v ?? '').trim()) ? null : 'Use 3–30 lowercase letters, numbers or _',
              ),
              const SizedBox(height: 8),
              TextFormField(
                controller: _bioController,
                maxLines: 3,
                maxLength: 240,
                decoration: const InputDecoration(labelText: 'Bio (optional)'),
              ),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
              ],
              const SizedBox(height: 22),
              FilledButton(
                onPressed: _saving ? null : _save,
                child: Text(_saving ? 'Saving…' : 'Save changes'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
