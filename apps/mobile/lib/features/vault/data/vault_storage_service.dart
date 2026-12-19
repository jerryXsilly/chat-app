import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:cryptography/cryptography.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gal/gal.dart';
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';
import '../../../core/network/api_client.dart';
import 'vault_crypto_service.dart';
import 'vault_models.dart';

class VaultIndex {
  const VaultIndex({
    required this.albums,
    required this.items,
  });

  final List<VaultAlbumModel> albums;
  final List<VaultItemModel> items;

  Map<String, dynamic> toJson() => {
        'albums': albums.map((a) => a.toJson()).toList(),
        'items': items.map((i) => i.toJson()).toList(),
      };

  factory VaultIndex.fromJson(Map<String, dynamic> json) => VaultIndex(
        albums: (json['albums'] as List<dynamic>? ?? const [])
            .map((e) => VaultAlbumModel.fromJson(e as Map<String, dynamic>))
            .toList(),
        items: (json['items'] as List<dynamic>? ?? const [])
            .map((e) => VaultItemModel.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
}

class VaultStorageService {
  VaultStorageService(this._crypto, this._apiClient);

  final VaultCryptoService _crypto;
  final ApiClient _apiClient;
  final _uuid = const Uuid();

  Future<Directory> _ensureVaultDir() async {
    final supportDir = await getApplicationSupportDirectory();
    final vaultDir = Directory('${supportDir.path}/vela_vault_blobs');
    if (!await vaultDir.exists()) {
      await vaultDir.create(recursive: true);
    }
    // Prevent Android media scanners from ever indexing encrypted vault storage.
    final nomedia = File('${vaultDir.path}/.nomedia');
    if (!await nomedia.exists()) {
      await nomedia.writeAsString('');
    }
    return vaultDir;
  }

  Future<VaultIndex> loadIndex(SecretKey vmk) async {
    final dir = await _ensureVaultDir();
    final indexFile = File('${dir.path}/vault_index.enc');
    if (!await indexFile.exists()) {
      return const VaultIndex(albums: [], items: []);
    }
    final packed = await indexFile.readAsString();
    final jsonStr = await _crypto.decryptUtf8WithVmk(packed, vmk);
    return VaultIndex.fromJson(jsonDecode(jsonStr) as Map<String, dynamic>);
  }

  Future<void> saveIndex(VaultIndex index, SecretKey vmk) async {
    final dir = await _ensureVaultDir();
    final indexFile = File('${dir.path}/vault_index.enc');
    final packed = await _crypto.encryptUtf8WithVmk(jsonEncode(index.toJson()), vmk);
    await indexFile.writeAsString(packed, flush: true);
  }

  Future<VaultItemModel> importMedia({
    required File sourceFile,
    required VaultMediaType mediaType,
    required SecretKey vmk,
    String? albumId,
    bool deleteSourceAfterImport = false,
  }) async {
    final plainBytes = await sourceFile.readAsBytes();
    final itemId = _uuid.v4();
    final encrypted = await _crypto.encryptItemMedia(
      plainBytes: plainBytes,
      vmk: vmk,
      itemId: itemId,
      albumId: albumId ?? 'root',
    );

    final dir = await _ensureVaultDir();
    final blobFileName = '$itemId.enc';
    final blobFile = File('${dir.path}/$blobFileName');
    await blobFile.writeAsBytes(encrypted.encryptedBlob, flush: true);

    // Verify decryption authentication tag immediately before optionally removing original.
    await _crypto.decryptItemMedia(
      encryptedBlob: encrypted.encryptedBlob,
      wrappedFileKeyB64: encrypted.wrappedFileKeyB64,
      vmk: vmk,
      itemId: itemId,
      albumId: albumId ?? 'root',
    );

    if (deleteSourceAfterImport && await sourceFile.exists()) {
      try {
        await sourceFile.delete();
      } catch (_) {
        // OS photo library deletions may require system MediaStore/PhotoKit confirmation.
      }
    }

    return VaultItemModel(
      id: itemId,
      albumId: albumId,
      mediaType: mediaType,
      localBlobFileName: blobFileName,
      wrappedFileKeyB64: encrypted.wrappedFileKeyB64,
      fileSizeBytes: encrypted.encryptedBlob.length,
      createdAt: DateTime.now(),
    );
  }

  Future<Uint8List> decryptItemBytes(VaultItemModel item, SecretKey vmk) async {
    final dir = await _ensureVaultDir();
    final blobFile = File('${dir.path}/${item.localBlobFileName}');
    final encryptedBlob = await blobFile.readAsBytes();
    return _crypto.decryptItemMedia(
      encryptedBlob: encryptedBlob,
      wrappedFileKeyB64: item.wrappedFileKeyB64,
      vmk: vmk,
      itemId: item.id,
      albumId: item.albumId ?? 'root',
    );
  }

  /// Creates an ephemeral playback file ONLY for in-app video playback; caller
  /// MUST delete it via `wipeTempPlaybackFile` when closing the viewer or locking.
  Future<File> createTempVideoPlaybackFile(VaultItemModel item, SecretKey vmk) async {
    final clearBytes = await decryptItemBytes(item, vmk);
    final tempDir = await getTemporaryDirectory();
    final file = File('${tempDir.path}/.vplay_${item.id}.mp4');
    await file.writeAsBytes(clearBytes, flush: true);
    return file;
  }

  Future<void> wipeTempPlaybackFiles() async {
    try {
      final tempDir = await getTemporaryDirectory();
      await for (final entity in tempDir.list()) {
        if (entity is File && entity.path.contains('.vplay_')) {
          await entity.delete();
        }
      }
    } catch (_) {}
  }

  Future<void> exportToDeviceGallery(VaultItemModel item, SecretKey vmk) async {
    final clearBytes = await decryptItemBytes(item, vmk);
    if (item.mediaType == VaultMediaType.image) {
      await Gal.putImageBytes(clearBytes);
    } else {
      final tempDir = await getTemporaryDirectory();
      final tempFile = File('${tempDir.path}/vela_export_${item.id}.mp4');
      await tempFile.writeAsBytes(clearBytes, flush: true);
      try {
        await Gal.putVideo(tempFile.path);
      } finally {
        if (await tempFile.exists()) await tempFile.delete();
      }
    }
  }

  Future<void> deleteLocalBlob(VaultItemModel item) async {
    final dir = await _ensureVaultDir();
    final blobFile = File('${dir.path}/${item.localBlobFileName}');
    if (await blobFile.exists()) {
      await blobFile.delete();
    }
    if (item.cloudItemId != null) {
      try {
        await _apiClient.dio.delete<void>('/vault/items/${item.cloudItemId}');
      } catch (_) {}
    }
  }

  Future<VaultItemModel> backupItemToCloud(VaultItemModel item, SecretKey vmk) async {
    final dir = await _ensureVaultDir();
    final blobFile = File('${dir.path}/${item.localBlobFileName}');
    final encryptedBytes = await blobFile.readAsBytes();

    final mediaTypeStr = item.mediaType == VaultMediaType.video ? 'VIDEO' : 'IMAGE';
    final presign = await _apiClient.dio.post<Map<String, dynamic>>(
      '/vault/items/presign-upload',
      data: {
        'mediaType': mediaTypeStr,
        'sizeBytes': encryptedBytes.length,
      },
    );

    final uploadUrl = presign.data!['uploadUrl'] as String;
    final blobObjectKey = presign.data!['blobObjectKey'] as String;

    final s3Dio = Dio();
    await s3Dio.put<void>(
      uploadUrl,
      data: Stream.fromIterable([encryptedBytes]),
      options: Options(
        headers: {
          'Content-Type': 'application/octet-stream',
          'Content-Length': encryptedBytes.length,
        },
      ),
    );

    final encryptedMeta = await _crypto.encryptUtf8WithVmk(
      jsonEncode(item.toJson()),
      vmk,
    );

    final created = await _apiClient.dio.post<Map<String, dynamic>>(
      '/vault/items',
      data: {
        'id': item.id,
        'mediaType': mediaTypeStr,
        'blobObjectKey': blobObjectKey,
        'encryptedMetaBlob': encryptedMeta,
        'metaNonce': 'embedded',
        'blobSizeBytes': encryptedBytes.length,
      },
    );

    return item.copyWith(cloudItemId: created.data!['id'] as String);
  }
}

final vaultStorageServiceProvider = Provider<VaultStorageService>((ref) {
  return VaultStorageService(
    ref.watch(vaultCryptoServiceProvider),
    ref.watch(apiClientProvider),
  );
});
