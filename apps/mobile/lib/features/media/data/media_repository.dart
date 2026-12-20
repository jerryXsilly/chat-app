import 'dart:io';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gal/gal.dart';
import 'package:path_provider/path_provider.dart';
import '../../../core/config/app_config.dart';
import '../../../core/crypto/e2ee_service.dart';
import '../../../core/network/api_client.dart';

/// Largest attachment the app sends. Media is encrypted in memory, so this
/// keeps peak memory use reasonable on older phones.
const maxAttachmentBytes = 64 * 1024 * 1024;

/// Mime type the server stores for generic files: the real type and the file
/// name travel inside the end-to-end encrypted message instead.
const fileTransportMime = 'application/octet-stream';

class MediaRepository {
  MediaRepository(this._client, this._e2ee, {this.tempDirectory});
  final Directory? tempDirectory;

  final ApiClient _client;
  final E2eeService _e2ee;

  Future<Directory> _tempDir() async => tempDirectory ?? await getTemporaryDirectory();

  Future<String> uploadEncryptedMedia({
    required String conversationId,
    required File file,
    required String mimeType,
    required String? peerPublicKey,
    void Function(double progress)? onProgress,
  }) async {
    try {
      final length = await file.length();
      if (length == 0) throw ApiException('That file is empty.');
      if (length > maxAttachmentBytes) {
        throw ApiException('Attachments larger than 64 MB cannot be sent.');
      }
      final plainBytes = await file.readAsBytes();
      final encrypted = await _e2ee.encryptMediaBytes(
        plainBytes: plainBytes,
        peerPublicKeyB64: peerPublicKey,
      );

      final presign = await _client.dio.post<Map<String, dynamic>>(
        '/media/presign-upload',
        data: {
          'conversationId': conversationId,
          'mimeType': mimeType,
          'sizeBytes': encrypted.encryptedBytes.length,
          'sha256': encrypted.sha256Hex,
          'mediaKeyEncrypted': encrypted.wrappedKeyB64,
        },
      );

      final mediaId = presign.data!['mediaId'] as String;
      final uploadUrl = presign.data!['uploadUrl'] as String;

      await Dio().put<void>(
        AppConfig.transferUrl(uploadUrl),
        data: Stream.value(encrypted.encryptedBytes),
        options: Options(
          headers: {
            'Content-Type': mimeType,
            'Content-Length': encrypted.encryptedBytes.length,
          },
        ),
        onSendProgress: (sent, total) {
          if (total > 0) onProgress?.call(sent / total);
        },
      );

      await _client.dio.post<void>(
        '/media/$mediaId/complete',
        data: {'sha256': encrypted.sha256Hex},
      );

      return mediaId;
    } catch (e) {
      throw ApiClient.parseError(e);
    }
  }

  /// Downloads and decrypts an attachment into the app's private cache.
  ///
  /// [fileName] is used for generic files (it comes from the decrypted
  /// message); photos and videos get a name derived from their type.
  /// [alternatePeerKeys] are earlier chat keys of the peer, so attachments
  /// from before a key reset still open.
  Future<({File localFile, String mimeType})> downloadAndDecryptMedia({
    required String mediaId,
    required String peerPublicKey,
    Iterable<String?> alternatePeerKeys = const [],
    String? fileName,
    void Function(double progress)? onProgress,
  }) async {
    try {
      final presign = await _client.dio.get<Map<String, dynamic>>(
        '/media/$mediaId/presign-download',
      );
      final downloadUrl = presign.data!['downloadUrl'] as String;
      final mimeType = presign.data!['mimeType'] as String;
      final wrappedKey = presign.data!['mediaKeyEncrypted'] as String?;
      // Every attachment Vela sends is end-to-end encrypted. Anything else was
      // not produced by a Vela client and is refused rather than displayed.
      if (wrappedKey == null || wrappedKey.isEmpty) {
        throw ApiException('This attachment is not end-to-end encrypted and was blocked.');
      }

      final response = await Dio().get<List<int>>(
        AppConfig.transferUrl(downloadUrl),
        options: Options(responseType: ResponseType.bytes),
        onReceiveProgress: (received, total) {
          if (total > 0) onProgress?.call(received / total);
        },
      );

      final decrypted = await _e2ee.decryptMediaBytes(
        encryptedBlob: response.data ?? Uint8List(0),
        wrappedKeyB64: wrappedKey,
        peerPublicKeyB64: peerPublicKey,
        alternatePeerKeys: alternatePeerKeys,
      );

      final dir = await _tempDir();
      final File outFile;
      if (fileName != null) {
        // Shared directory: files here can be handed to other apps (FileProvider).
        final folder = Directory('${dir.path}/vela_shared/$mediaId');
        await folder.create(recursive: true);
        outFile = File('${folder.path}/${safeFileName(fileName)}');
      } else {
        outFile = File('${dir.path}/vela_media_$mediaId.${extensionFor(mimeType)}');
      }
      await outFile.writeAsBytes(decrypted, flush: true);
      return (localFile: outFile, mimeType: mimeType);
    } catch (e) {
      throw ApiClient.parseError(e);
    }
  }

  Future<void> saveToDeviceGallery(File file, {required bool isVideo}) async {
    if (isVideo) {
      await Gal.putVideo(file.path);
    } else {
      await Gal.putImage(file.path);
    }
  }

  /// Removes decrypted copies of chat media from the cache (sign-out, startup).
  Future<void> purgeDecryptedCache() async {
    try {
      final dir = await _tempDir();
      if (!await dir.exists()) return;
      await for (final entry in dir.list()) {
        final name = entry.uri.pathSegments.where((s) => s.isNotEmpty).lastOrNull ?? '';
        if (name == 'vela_shared' || name == 'vela_picked' || name.startsWith('vela_media_')) {
          await entry.delete(recursive: true);
        }
      }
    } catch (_) {
      // Best effort: the OS clears the cache directory eventually.
    }
  }

  static String extensionFor(String mimeType) {
    switch (mimeType) {
      case 'image/png':
        return 'png';
      case 'image/webp':
        return 'webp';
      case 'image/jpeg':
        return 'jpg';
      case 'video/quicktime':
        return 'mov';
      case 'video/mp4':
        return 'mp4';
      default:
        return 'bin';
    }
  }

  /// Mime type for a photo or video picked from the gallery or camera.
  static String mediaMimeFor(String path, {required bool isVideo}) {
    final lower = path.toLowerCase();
    if (isVideo) return lower.endsWith('.mov') ? 'video/quicktime' : 'video/mp4';
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.webp')) return 'image/webp';
    return 'image/jpeg';
  }

  /// A file name that is safe to create on disk (no path separators).
  static String safeFileName(String name) {
    var cleaned = name.replaceAll(RegExp(r'[^A-Za-z0-9._()\- ]'), '_').trim();
    if (cleaned.length > 100) {
      final dot = cleaned.lastIndexOf('.');
      final ext = dot > 0 && cleaned.length - dot <= 10 ? cleaned.substring(dot) : '';
      cleaned = cleaned.substring(0, 100 - ext.length) + ext;
    }
    if (cleaned.isEmpty || cleaned == '.' || cleaned == '..') cleaned = 'file';
    return cleaned;
  }
}

final mediaRepositoryProvider = Provider<MediaRepository>((ref) {
  return MediaRepository(
    ref.watch(apiClientProvider),
    ref.watch(e2eeServiceProvider),
  );
});
