import 'dart:io';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:video_player/video_player.dart';
import '../../../core/network/api_client.dart';
import '../data/media_repository.dart';

class MediaViewerScreen extends ConsumerStatefulWidget {
  const MediaViewerScreen({
    super.key,
    required this.mediaId,
    required this.peerPublicKey,
    required this.isVideo,
    this.alternatePeerKeys = const [],
  });

  final String mediaId;
  final String peerPublicKey;
  final bool isVideo;

  /// Earlier chat keys of the peer (attachments sent before a key reset).
  final List<String> alternatePeerKeys;

  @override
  ConsumerState<MediaViewerScreen> createState() => _MediaViewerScreenState();
}

class _MediaViewerScreenState extends ConsumerState<MediaViewerScreen> {
  File? _file;
  VideoPlayerController? _videoController;
  double _progress = 0;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadMedia();
  }

  @override
  void dispose() {
    _videoController?.removeListener(_onVideoChanged);
    _videoController?.dispose();
    // The decrypted copy only lives while it is on screen.
    final file = _file;
    if (file != null) file.delete().then((_) {}, onError: (Object _) {});
    super.dispose();
  }

  void _onVideoChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _loadMedia() async {
    setState(() {
      _loading = true;
      _error = null;
      _progress = 0;
    });
    try {
      final result = await ref.read(mediaRepositoryProvider).downloadAndDecryptMedia(
            mediaId: widget.mediaId,
            peerPublicKey: widget.peerPublicKey,
            alternatePeerKeys: widget.alternatePeerKeys,
            onProgress: (p) {
              if (mounted) setState(() => _progress = p);
            },
          );
      if (!mounted) {
        result.localFile.delete().then((_) {}, onError: (Object _) {});
        return;
      }
      _file = result.localFile;
      if (widget.isVideo) {
        final controller = VideoPlayerController.file(result.localFile);
        await controller.initialize();
        controller.addListener(_onVideoChanged);
        if (!mounted) {
          controller.dispose();
          return;
        }
        _videoController = controller;
      }
      setState(() => _loading = false);
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = ApiClient.parseError(e).message;
          _loading = false;
        });
      }
    }
  }

  Future<void> _saveToGallery() async {
    final file = _file;
    if (file == null) return;
    try {
      await ref.read(mediaRepositoryProvider).saveToDeviceGallery(file, isVideo: widget.isVideo);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Saved to your gallery (outside Vela\'s encryption)')),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not save. Allow Vela to add photos in Android settings.')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final video = _videoController;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(widget.isVideo ? 'Video' : 'Photo'),
        actions: [
          if (_file != null && !_loading)
            IconButton(
              tooltip: 'Save to gallery',
              icon: const Icon(Icons.download_rounded),
              onPressed: _saveToGallery,
            ),
        ],
      ),
      body: Center(
        child: _loading
            ? Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircularProgressIndicator(value: _progress > 0 ? _progress : null),
                  const SizedBox(height: 12),
                  Text(
                    'Decrypting… ${(_progress * 100).toStringAsFixed(0)}%',
                    style: const TextStyle(color: Colors.white70),
                  ),
                ],
              )
            : _error != null
                ? Padding(
                    padding: const EdgeInsets.all(32),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.broken_image_outlined, color: Colors.white70, size: 40),
                        const SizedBox(height: 12),
                        Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white)),
                        const SizedBox(height: 12),
                        FilledButton.tonal(onPressed: _loadMedia, child: const Text('Try again')),
                      ],
                    ),
                  )
                : widget.isVideo && video != null
                    ? AspectRatio(
                        aspectRatio: video.value.aspectRatio,
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            VideoPlayer(video),
                            Positioned(
                              left: 0,
                              right: 0,
                              bottom: 0,
                              child: VideoProgressIndicator(video, allowScrubbing: true),
                            ),
                            IconButton.filled(
                              iconSize: 46,
                              tooltip: video.value.isPlaying ? 'Pause' : 'Play',
                              icon: Icon(video.value.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded),
                              onPressed: () => video.value.isPlaying ? video.pause() : video.play(),
                            ),
                          ],
                        ),
                      )
                    : InteractiveViewer(
                        maxScale: 5,
                        child: Image.file(_file!, fit: BoxFit.contain),
                      ),
      ),
    );
  }
}
