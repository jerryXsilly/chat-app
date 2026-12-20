enum VaultAuthMode { pin, password }

enum VaultMediaType { image, video }

enum VaultAutoLockDuration {
  immediate(0, 'When leaving Vault'),
  seconds30(30, '30 seconds'),
  minute1(60, '1 minute'),
  minutes5(300, '5 minutes');

  const VaultAutoLockDuration(this.seconds, this.label);
  final int seconds;
  final String label;

  static VaultAutoLockDuration fromSeconds(int s) {
    return VaultAutoLockDuration.values.firstWhere(
      (e) => e.seconds == s,
      orElse: () => VaultAutoLockDuration.seconds30,
    );
  }
}

class VaultAlbumModel {
  const VaultAlbumModel({
    required this.id,
    required this.name,
    required this.createdAt,
    this.syncedToCloud = false,
  });

  final String id;
  final String name;
  final DateTime createdAt;
  final bool syncedToCloud;

  VaultAlbumModel copyWith({String? name, bool? syncedToCloud}) {
    return VaultAlbumModel(
      id: id,
      name: name ?? this.name,
      createdAt: createdAt,
      syncedToCloud: syncedToCloud ?? this.syncedToCloud,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'createdAt': createdAt.toIso8601String(),
        'syncedToCloud': syncedToCloud,
      };

  factory VaultAlbumModel.fromJson(Map<String, dynamic> json) => VaultAlbumModel(
        id: json['id'] as String,
        name: json['name'] as String,
        createdAt: DateTime.parse(json['createdAt'] as String),
        syncedToCloud: (json['syncedToCloud'] as bool?) ?? false,
      );
}

class VaultItemModel {
  const VaultItemModel({
    required this.id,
    this.albumId,this.originalAlbumId,
    required this.mediaType,
    required this.localBlobFileName,
    required this.wrappedFileKeyB64,
    required this.fileSizeBytes,
    required this.createdAt,
    this.cloudItemId,
  });

  final String id;
  final String? albumId;
  final String? originalAlbumId;
  String get bindingAlbum=>originalAlbumId??albumId??'root';
  final VaultMediaType mediaType;
  final String localBlobFileName;
  final String wrappedFileKeyB64;
  final int fileSizeBytes;
  final DateTime createdAt;
  final String? cloudItemId;

  VaultItemModel copyWith({String? albumId, String? cloudItemId,bool moveToRoot=false}) {
    return VaultItemModel(
      id: id,
      albumId:moveToRoot?null:albumId ?? this.albumId,originalAlbumId:bindingAlbum,
      mediaType: mediaType,
      localBlobFileName: localBlobFileName,
      wrappedFileKeyB64: wrappedFileKeyB64,
      fileSizeBytes: fileSizeBytes,
      createdAt: createdAt,
      cloudItemId: cloudItemId ?? this.cloudItemId,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'albumId': albumId,'originalAlbumId':bindingAlbum,
        'mediaType': mediaType.name,
        'localBlobFileName': localBlobFileName,
        'wrappedFileKeyB64': wrappedFileKeyB64,
        'fileSizeBytes': fileSizeBytes,
        'createdAt': createdAt.toIso8601String(),
        'cloudItemId': cloudItemId,
      };

  factory VaultItemModel.fromJson(Map<String, dynamic> json) => VaultItemModel(
        id: json['id'] as String,
        albumId: json['albumId'] as String?,originalAlbumId:json['originalAlbumId'] as String?,
        mediaType: json['mediaType'] == 'video'
            ? VaultMediaType.video
            : VaultMediaType.image,
        localBlobFileName: json['localBlobFileName'] as String,
        wrappedFileKeyB64: json['wrappedFileKeyB64'] as String,
        fileSizeBytes: json['fileSizeBytes'] as int,
        createdAt: DateTime.parse(json['createdAt'] as String),
        cloudItemId: json['cloudItemId'] as String?,
      );
}
