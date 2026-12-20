import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// A document the user picked with the system file picker. The content was
/// copied into the app's private cache, so [path] is always readable.
class PickedDeviceFile {
  const PickedDeviceFile({
    required this.path,
    required this.name,
    required this.sizeBytes,
    required this.mimeType,
  });

  final String path;
  final String name;
  final int sizeBytes;
  final String mimeType;
}

class DeviceFilesException implements Exception {
  const DeviceFilesException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// System document picker / saver / opener (Android Storage Access Framework,
/// channel `app.vela/files` in `VelaPlatform.kt`). Needs no storage permission.
class DeviceFiles {
  const DeviceFiles();
  static const _channel = MethodChannel('app.vela/files');

  bool get supported => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  Never _fail(PlatformException e) {
    switch (e.code) {
      case 'too_large':
        throw const DeviceFilesException('That file is too large to send (limit 64 MB).');
      case 'no_app':
        throw const DeviceFilesException('No app on this device can open this file type. Save it instead.');
      case 'busy':
        throw const DeviceFilesException('Another file dialog is already open.');
      default:
        throw DeviceFilesException(e.message ?? 'The file could not be processed.');
    }
  }

  /// Lets the user choose any document. Returns null when cancelled.
  Future<PickedDeviceFile?> pick() async {
    if (!supported) throw const DeviceFilesException('File sharing is available on Android.');
    try {
      final result = await _channel.invokeMapMethod<String, dynamic>('pick');
      if (result == null) return null;
      return PickedDeviceFile(
        path: result['path'] as String,
        name: (result['name'] as String?) ?? 'file',
        sizeBytes: (result['size'] as num?)?.toInt() ?? 0,
        mimeType: (result['mimeType'] as String?) ?? 'application/octet-stream',
      );
    } on PlatformException catch (e) {
      _fail(e);
    } on MissingPluginException {
      throw const DeviceFilesException('File sharing is not available in this build.');
    }
  }

  /// Asks where to save [path] (system "Save as" dialog). Returns false when
  /// the user cancelled.
  Future<bool> save({required String path, required String name, required String mimeType}) async {
    if (!supported) throw const DeviceFilesException('Saving files is available on Android.');
    try {
      return await _channel.invokeMethod<bool>('save', {'path': path, 'name': name, 'mimeType': mimeType}) ?? false;
    } on PlatformException catch (e) {
      _fail(e);
    } on MissingPluginException {
      throw const DeviceFilesException('Saving files is not available in this build.');
    }
  }

  /// Opens a decrypted file with another app (read-only, temporary access).
  Future<void> open({required String path, required String mimeType}) async {
    if (!supported) throw const DeviceFilesException('Opening files is available on Android.');
    try {
      await _channel.invokeMethod<void>('open', {'path': path, 'mimeType': mimeType});
    } on PlatformException catch (e) {
      _fail(e);
    } on MissingPluginException {
      throw const DeviceFilesException('Opening files is not available in this build.');
    }
  }
}

final deviceFilesProvider = Provider<DeviceFiles>((ref) => const DeviceFiles());
