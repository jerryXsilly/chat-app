import 'dart:io';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gal/gal.dart';
import 'package:path_provider/path_provider.dart';
import '../../../core/crypto/e2ee_service.dart';
import '../../../core/network/api_client.dart';

class MediaRepository {
  MediaRepository(this._client, this._e2ee);

  final ApiClient _client;
  final E2eeService _e2ee;

  Future<String> uploadEncryptedMedia({
    required String conversationId,
    required File file,
    required String mimeType,
    required String? peerPublicKey,
    void Function(double progress)? onProgress,
  }) async {
    try {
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

      final s3Dio = Dio();
      await s3Dio.put<void>(
        uploadUrl,
        data: Stream.fromIterable([encrypted.encryptedBytes]),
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

  Future<({File localFile, String mimeType})> downloadAndDecryptMedia({
    required String mediaId,
    required String peerPublicKey,
    void Function(double progress)? onProgress,
  }) async {
    try {
      final presign = await _client.dio.get<Map<String, dynamic>>(
        '/media/$mediaId/presign-download',
      );
      final downloadUrl = presign.data!['downloadUrl'] as String;
      final mimeType = presign.data!['mimeType'] as String;
      final wrappedKey = presign.data!['mediaKeyEncrypted'] as String?;

      final s3Dio = Dio();
      final response = await s3Dio.get<List<int>>(
        downloadUrl,
        options: Options(responseType: ResponseType.bytes),
        onReceiveProgress: (received, total) {
          if (total > 0) onProgress?.call(received / total);
        },
      );

      final rawBytes = response.data ?? <int>[];
      final decrypted = wrappedKey != null && wrappedKey.isNotEmpty
          ? await _e2ee.decryptMediaBytes(
              encryptedBlob: rawBytes,
              wrappedKeyB64: wrappedKey,
              peerPublicKeyB64: peerPublicKey,
            )
          : rawBytes;

      final dir = await getTemporaryDirectory();
      final ext = mimeType.startsWith('video/') ? 'mp4' : 'jpg';
      final outFile = File('${dir.path}/vela_media_$mediaId.$ext');
      await outFile.writeAsBytes(Uint8List.fromList(decrypted), flush: true);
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
}

final mediaRepositoryProvider = Provider<MediaRepository>((ref) {
  return MediaRepository(
    ref.watch(apiClientProvider),
    ref.watch(e2eeServiceProvider),
  );
});
