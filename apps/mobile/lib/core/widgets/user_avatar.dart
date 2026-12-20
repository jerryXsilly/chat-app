import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../features/auth/data/auth_repository.dart';
import '../theme/vela_theme.dart';

/// Profile photo bytes per stored object. A new photo gets a new object key,
/// so successful downloads can be kept for the whole session; failures are
/// retried the next time the avatar is shown.
final avatarBytesProvider =
    FutureProvider.autoDispose.family<Uint8List?, ({String userId, String objectKey})>((ref, arg) async {
  final url = await ref.read(authRepositoryProvider).avatarUrl(arg.userId);
  if (url == null) return null;
  final res = await Dio(BaseOptions(connectTimeout: const Duration(seconds: 10)))
      .get<List<int>>(url, options: Options(responseType: ResponseType.bytes));
  final data = res.data;
  if (data == null || data.isEmpty) return null;
  ref.keepAlive();
  return Uint8List.fromList(data);
});

/// Round avatar: the profile photo when there is one, otherwise initials.
class UserAvatar extends ConsumerWidget {
  const UserAvatar({
    super.key,
    required this.userId,
    required this.name,
    this.objectKey,
    this.radius = 22,
    this.online = false,
  });

  final String userId;
  final String name;
  final String? objectKey;
  final double radius;
  final bool online;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final key = objectKey;
    final bytes = key == null || key.isEmpty
        ? null
        : ref.watch(avatarBytesProvider((userId: userId, objectKey: key))).valueOrNull;
    final initial = name.trim().isNotEmpty ? name.trim()[0].toUpperCase() : '?';

    final avatar = CircleAvatar(
      radius: radius,
      backgroundColor: VelaColors.primarySoft,
      backgroundImage: bytes != null ? MemoryImage(bytes) : null,
      child: bytes != null
          ? null
          : Text(
              initial,
              style: TextStyle(
                fontSize: radius * 0.8,
                fontWeight: FontWeight.w700,
                color: theme.colorScheme.primary,
              ),
            ),
    );

    return Semantics(
      label: online ? '$name, online' : name,
      image: true,
      child: ExcludeSemantics(
        child: online
            ? Stack(
                clipBehavior: Clip.none,
                children: [
                  avatar,
                  Positioned(
                    right: 0,
                    bottom: 0,
                    child: Container(
                      width: radius * 0.55,
                      height: radius * 0.55,
                      decoration: BoxDecoration(
                        color: Colors.green,
                        shape: BoxShape.circle,
                        border: Border.all(color: theme.scaffoldBackgroundColor, width: 2),
                      ),
                    ),
                  ),
                ],
              )
            : avatar,
      ),
    );
  }
}
