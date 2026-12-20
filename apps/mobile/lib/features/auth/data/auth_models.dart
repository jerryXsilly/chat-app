class UserProfileModel {
  const UserProfileModel({
    required this.userId,
    required this.username,
    required this.displayName,
    this.bio,
    this.avatarObjectKey,
    this.publicIdentityKey,
    this.isOnline = false,
    this.lastSeenAt,
  });

  final String userId;
  final String username;
  final String displayName;
  final String? bio;
  final String? avatarObjectKey;
  final String? publicIdentityKey;
  final bool isOnline;
  final DateTime? lastSeenAt;

  UserProfileModel copyWith({
    String? displayName,
    String? avatarObjectKey,
    String? publicIdentityKey,
    bool? isOnline,
    DateTime? lastSeenAt,
  }) {
    return UserProfileModel(
      userId: userId,
      username: username,
      displayName: displayName ?? this.displayName,
      bio: bio,
      avatarObjectKey: avatarObjectKey ?? this.avatarObjectKey,
      publicIdentityKey: publicIdentityKey ?? this.publicIdentityKey,
      isOnline: isOnline ?? this.isOnline,
      lastSeenAt: lastSeenAt ?? this.lastSeenAt,
    );
  }

  factory UserProfileModel.fromJson(Map<String, dynamic> json) {
    return UserProfileModel(
      userId: json['userId'] as String,
      username: json['username'] as String,
      displayName: json['displayName'] as String,
      bio: json['bio'] as String?,
      avatarObjectKey: json['avatarObjectKey'] as String?,
      publicIdentityKey: json['publicIdentityKey'] as String?,
      isOnline: (json['isOnline'] as bool?) ?? false,
      lastSeenAt: json['lastSeenAt'] != null
          ? DateTime.tryParse(json['lastSeenAt'] as String)
          : null,
    );
  }
}

class PrivacySettingsModel {
  const PrivacySettingsModel({
    required this.lastSeenVisibility,
    required this.onlineVisibility,
    required this.readReceiptsEnabled,
    required this.allowCallsFrom,
    required this.notifyMessages,
    required this.notifyCalls,
    required this.vaultBackupEnabled,
  });

  final String lastSeenVisibility;
  final String onlineVisibility;
  final bool readReceiptsEnabled;
  final String allowCallsFrom;
  final bool notifyMessages;
  final bool notifyCalls;
  final bool vaultBackupEnabled;

  factory PrivacySettingsModel.fromJson(Map<String, dynamic> json) {
    return PrivacySettingsModel(
      lastSeenVisibility: (json['lastSeenVisibility'] as String?) ?? 'EVERYONE',
      onlineVisibility: (json['onlineVisibility'] as String?) ?? 'EVERYONE',
      readReceiptsEnabled: (json['readReceiptsEnabled'] as bool?) ?? true,
      allowCallsFrom: (json['allowCallsFrom'] as String?) ?? 'EVERYONE',
      notifyMessages: (json['notifyMessages'] as bool?) ?? true,
      notifyCalls: (json['notifyCalls'] as bool?) ?? true,
      vaultBackupEnabled: (json['vaultBackupEnabled'] as bool?) ?? false,
    );
  }
}

class UserModel {
  const UserModel({
    required this.id,
    this.email,
    this.phoneE164,
    required this.isVerified,
    required this.profile,
    this.privacySettings,
  });

  final String id;
  final String? email;
  final String? phoneE164;
  final bool isVerified;
  final UserProfileModel profile;
  final PrivacySettingsModel? privacySettings;

  factory UserModel.fromJson(Map<String, dynamic> json) {
    return UserModel(
      id: json['id'] as String,
      email: json['email'] as String?,
      phoneE164: json['phoneE164'] as String?,
      isVerified: (json['isVerified'] as bool?) ?? false,
      profile: UserProfileModel.fromJson(
        json['profile'] as Map<String, dynamic>,
      ),
      privacySettings: json['privacySettings'] != null
          ? PrivacySettingsModel.fromJson(
              json['privacySettings'] as Map<String, dynamic>,
            )
          : null,
    );
  }
}

class DeviceSessionModel {
  const DeviceSessionModel({
    required this.id,
    required this.deviceName,
    required this.platform,
    required this.lastActiveAt,
    required this.createdAt,
    required this.isCurrent,
  });

  final String id;
  final String deviceName;
  final String platform;
  final DateTime lastActiveAt;
  final DateTime createdAt;
  final bool isCurrent;

  factory DeviceSessionModel.fromJson(Map<String, dynamic> json) {
    return DeviceSessionModel(
      id: json['id'] as String,
      deviceName: json['deviceName'] as String,
      platform: json['platform'] as String,
      lastActiveAt: DateTime.parse(json['lastActiveAt'] as String),
      createdAt: DateTime.parse(json['createdAt'] as String),
      isCurrent: (json['isCurrent'] as bool?) ?? false,
    );
  }
}

class BlockedUserModel {
  const BlockedUserModel({
    required this.userId,
    required this.username,
    required this.displayName,
  });

  final String userId;
  final String username;
  final String displayName;

  factory BlockedUserModel.fromJson(Map<String, dynamic> json) {
    final blocked = json['blocked'] as Map<String, dynamic>;
    final profile = blocked['profile'] as Map<String, dynamic>?;
    return BlockedUserModel(
      userId: blocked['id'] as String,
      username: (profile?['username'] as String?) ?? 'unknown',
      displayName: (profile?['displayName'] as String?) ?? 'Unknown User',
    );
  }
}
