import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:video_player/video_player.dart';
import '../data/media_repository.dart';

class MediaViewerScreen extends ConsumerStatefulWidget {
  const MediaViewerScreen({
    super.key,
    required this.mediaId,
    required this.peerPublicKey,
    required this.isVideo,
  });

  final String mediaId;
  final String peerPublicKey;
  final bool isVideo;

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
    _videoController?.dispose();
    super.dispose();
  }

  Future<void> _loadMedia() async {
    try {
      final result = await ref.read(mediaRepositoryProvider).downloadAndDecryptMedia(
            mediaId: widget.mediaId,
            peerPublicKey: widget.peerPublicKey,
            onProgress: (p) {
              if (mounted) setState(() => _progress = p);
            },
          );
      if (widget.isVideo) {
        final controller = VideoPlayerController.file(result.localFile);
        await controller.initialize();
        _videoController = controller;
      }
      if (mounted) {
        setState(() {
          _file = result.localFile;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString();
          _loading = false;
        });
      }
    }
  }

  Future<void> _saveToGallery() async {
    if (_file == null) return;
    try {
      await ref.read(mediaRepositoryProvider).saveToDeviceGallery(
            _file!,
            isVideo: widget.isVideo,
          );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Saved to device gallery')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.toString())),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(widget.isVideo ? 'Video' : 'Photo'),
        actions: [
          if (_file != null)
            IconButton(
              tooltip: 'Save to Gallery',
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
                    'Decrypting media... ${(_progress * 100).toStringAsFixed(0)}%',
                    style: const TextStyle(color: Colors.white70),
                  ),
                ],
              )
            : _error != null
                ? Text(_error!, style: const TextStyle(color: Colors.redAccent))
                : widget.isVideo && _videoController != null
                    ? AspectRatio(
                        aspectRatio: _videoController!.value.aspectRatio,
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            VideoPlayer(_videoController!),
                            IconButton.filled(
                              iconSize: 46,
                              icon: Icon(
                                _videoController!.value.isPlaying
                                    ? Icons.pause_rounded
                                    : Icons.play_arrow_rounded,
                              ),
                              onPressed: () {
                                setState(() {
                                  if (_videoController!.value.isPlaying) {
                                    _videoController!.pause();
                                  } else {
                                    _videoController!.play();
                                  }
                                });
                              },
                            ),
                          ],
                        ),
                      )
                    : InteractiveViewer(
                        child: Image.file(_file!, fit: BoxFit.contain),
                      ),
      ),
    );
  }
}
