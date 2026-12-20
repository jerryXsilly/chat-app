import 'dart:io';
import 'dart:typed_data';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:video_player/video_player.dart';
import '../../../core/theme/vela_theme.dart';
import '../data/vault_models.dart';
import '../data/vault_storage_service.dart';
import 'vault_controller.dart';

class VaultMediaViewerScreen extends ConsumerStatefulWidget {
  const VaultMediaViewerScreen({super.key, required this.item});

  final VaultItemModel item;

  @override
  ConsumerState<VaultMediaViewerScreen> createState() =>
      _VaultMediaViewerScreenState();
}

class _VaultMediaViewerScreenState extends ConsumerState<VaultMediaViewerScreen> {
  Uint8List? _imageBytes;
  VideoPlayerController? _videoController;
  File? _tempVideoFile;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadDecrypted();
  }

  @override
  void dispose() {
    _videoController?.dispose();
    if (_tempVideoFile != null && _tempVideoFile!.existsSync()) {
      _tempVideoFile!.deleteSync();
    }
    super.dispose();
  }

  Future<void> _loadDecrypted() async {
    final vmk = ref.read(vaultControllerProvider.notifier).activeVmk;
    if (vmk == null) {
      setState(() {
        _error = 'Vault is locked';
        _loading = false;
      });
      return;
    }

    try {
      final storage = ref.read(vaultStorageServiceProvider);
      if (widget.item.mediaType == VaultMediaType.image) {
        final bytes = await storage.decryptItemBytes(widget.item, vmk);
        if (mounted) {
          setState(() {
            _imageBytes = bytes;
            _loading = false;
          });
        }
      } else {
        final file = await storage.createTempVideoPlaybackFile(widget.item, vmk);
        _tempVideoFile = file;
        final controller = VideoPlayerController.file(file);
        await controller.initialize();
        _videoController = controller;
        if (mounted) setState(() => _loading = false);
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

  @override
  Widget build(BuildContext context) {
    if(ref.watch(vaultControllerProvider).status!=VaultStatus.unlocked){
      _videoController?.pause();
      _imageBytes=null;
      WidgetsBinding.instance.addPostFrameCallback((_){if(mounted)Navigator.of(context).pop();});
      return const Scaffold(backgroundColor:Colors.black);
    }
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: const Text('Protected Media'),
        actions: [
          IconButton(
            tooltip: 'Export to Device Gallery',
            icon: const Icon(Icons.ios_share_rounded),
            onPressed: () async {
              await ref
                  .read(vaultControllerProvider.notifier)
                  .exportItemToGallery(widget.item);
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Exported to device gallery')),
                );
              }
            },
          ),
          IconButton(
            tooltip: 'Delete Permanently',
            icon: const Icon(Icons.delete_outline_rounded, color: VelaColors.danger),
            onPressed: () async {
              await ref.read(vaultControllerProvider.notifier).deleteItem(widget.item);
              if (context.mounted) Navigator.pop(context);
            },
          ),
        ],
      ),
      body: Center(
        child: _loading
            ? const CircularProgressIndicator()
            : _error != null
                ? Text(_error!, style: const TextStyle(color: Colors.redAccent))
                : _imageBytes != null
                    ? InteractiveViewer(
                        child: Image.memory(_imageBytes!, fit: BoxFit.contain),
                      )
                    : _videoController != null
                        ? AspectRatio(
                            aspectRatio: _videoController!.value.aspectRatio,
                            child: Stack(
                              alignment: Alignment.center,
                              children: [
                                VideoPlayer(_videoController!),
                                IconButton.filled(
                                  iconSize: 44,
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
                        : const SizedBox.shrink(),
      ),
    );
  }
}
