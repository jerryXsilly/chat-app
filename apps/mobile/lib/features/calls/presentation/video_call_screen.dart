import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:go_router/go_router.dart';
import '../../../core/theme/vela_theme.dart';
import 'call_controller.dart';

class VideoCallScreen extends ConsumerStatefulWidget {
  const VideoCallScreen({super.key});

  @override
  ConsumerState<VideoCallScreen> createState() => _VideoCallScreenState();
}

class _VideoCallScreenState extends ConsumerState<VideoCallScreen> {
  Timer? _closeTimer;
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    // Opened for a call that already finished (e.g. a stale notification).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final phase = ref.read(callControllerProvider).phase;
      if (phase == CallPhase.idle) _close();
      if (phase == CallPhase.ended) _scheduleClose(ref.read(callControllerProvider));
    });
  }

  @override
  void dispose() {
    _closeTimer?.cancel();
    super.dispose();
  }

  void _close() {
    _closeTimer?.cancel();
    // Resetting the call state below notifies the listener in build(), which
    // calls _close() again; only the first call may pop.
    if (_closing || !mounted) return;
    _closing = true;
    ref.read(callControllerProvider.notifier).resetToIdle();
    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/');
    }
  }

  void _scheduleClose(CallSessionState state) {
    _closeTimer?.cancel();
    // Leave errors on screen long enough to read.
    _closeTimer = Timer(Duration(milliseconds: state.error != null ? 4500 : 1500), _close);
  }

  static String _initial(String? name) {
    final trimmed = (name ?? '').trim();
    return trimmed.isEmpty ? '?' : trimmed.substring(0, 1).toUpperCase();
  }

  String _formatDuration(int seconds) {
    final mins = (seconds ~/ 60).toString().padLeft(2, '0');
    final secs = (seconds % 60).toString().padLeft(2, '0');
    return '$mins:$secs';
  }

  Future<void> _confirmLeave() async {
    final end = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('End the call?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Stay')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: VelaColors.danger),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('End call'),
          ),
        ],
      ),
    );
    if (end == true) {
      await ref.read(callControllerProvider.notifier).endCall();
      _close();
    }
  }

  @override
  Widget build(BuildContext context) {
    final callState = ref.watch(callControllerProvider);
    final controller = ref.read(callControllerProvider.notifier);

    ref.listen<CallSessionState>(callControllerProvider, (prev, next) {
      if (next.phase == CallPhase.ended && prev?.phase != CallPhase.ended) _scheduleClose(next);
      if (next.phase == CallPhase.idle && prev?.phase != CallPhase.idle) _close();
    });

    final video = callState.video;
    final statusLabel = switch (callState.phase) {
      CallPhase.outgoingRinging => callState.callId == null ? (video ? 'Starting camera…' : 'Calling…') : 'Ringing…',
      CallPhase.incomingRinging => video ? 'Incoming video call' : 'Incoming voice call',
      CallPhase.connecting => 'Connecting…',
      CallPhase.connected => _formatDuration(callState.durationSeconds),
      CallPhase.reconnecting => 'Reconnecting…',
      CallPhase.ended => callState.endReason ?? (callState.error != null ? 'Call failed' : 'Call ended'),
      CallPhase.idle => '',
    };

    return PopScope(
      canPop: !callState.isActive,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && callState.isActive) _confirmLeave();
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          fit: StackFit.expand,
          children: [
            if (video)
              RTCVideoView(
                controller.remoteRenderer,
                objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
              )
            else
              Center(
                child: ExcludeSemantics(
                  child: CircleAvatar(
                    radius: 64,
                    backgroundColor: Colors.white24,
                    child: Text(
                      _initial(callState.peerName),
                      style: const TextStyle(color: Colors.white, fontSize: 52, fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
              ),
            if (video && callState.phase != CallPhase.connected) Container(color: Colors.black54),
            SafeArea(
              child: Column(
                children: [
                  const SizedBox(height: 18),
                  Semantics(
                    header: true,
                    child: Text(
                      callState.peerName ?? (video ? 'Video call' : 'Voice call'),
                      style: const TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w700),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Semantics(
                    liveRegion: true,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                      decoration: BoxDecoration(color: Colors.white12, borderRadius: BorderRadius.circular(16)),
                      child: Text(statusLabel, style: const TextStyle(color: Colors.white, fontSize: 13)),
                    ),
                  ),
                  if (callState.error != null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(32, 16, 32, 0),
                      child: Text(
                        callState.error!,
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Colors.white, fontSize: 15),
                      ),
                    ),
                  const Spacer(),
                  if (callState.phase == CallPhase.incomingRinging)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 42),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        children: [
                          FloatingActionButton.large(
                            heroTag: 'reject_call',
                            tooltip: 'Decline',
                            backgroundColor: VelaColors.danger,
                            onPressed: controller.rejectIncomingCall,
                            child: const Icon(Icons.call_end_rounded, color: Colors.white),
                          ),
                          FloatingActionButton.large(
                            heroTag: 'accept_call',
                            tooltip: 'Answer',
                            backgroundColor: VelaColors.vaultShield,
                            onPressed: controller.acceptIncomingCall,
                            child: Icon(video ? Icons.videocam_rounded : Icons.call_rounded, color: Colors.white),
                          ),
                        ],
                      ),
                    )
                  else if (callState.phase == CallPhase.ended)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 36),
                      child: FilledButton.tonal(onPressed: _close, child: const Text('Close')),
                    )
                  else
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 28),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        children: [
                          _CallButton(
                            icon: callState.micMuted ? Icons.mic_off_rounded : Icons.mic_rounded,
                            label: callState.micMuted ? 'Unmute microphone' : 'Mute microphone',
                            active: callState.micMuted,
                            onTap: controller.toggleMute,
                          ),
                          if (video)
                            _CallButton(
                              icon: callState.cameraOff ? Icons.videocam_off_rounded : Icons.videocam_rounded,
                              label: callState.cameraOff ? 'Turn camera on' : 'Turn camera off',
                              active: callState.cameraOff,
                              onTap: controller.toggleCamera,
                            ),
                          _CallButton(
                            icon: callState.speakerOn ? Icons.volume_up_rounded : Icons.hearing_rounded,
                            label: callState.speakerOn ? 'Use earpiece' : 'Use speaker',
                            active: !callState.speakerOn,
                            onTap: controller.toggleSpeaker,
                          ),
                          if (video)
                            _CallButton(
                              icon: Icons.cameraswitch_rounded,
                              label: 'Switch camera',
                              onTap: controller.switchCamera,
                            ),
                          FloatingActionButton(
                            heroTag: 'end_call',
                            tooltip: 'End call',
                            backgroundColor: VelaColors.danger,
                            onPressed: () async {
                              await controller.endCall();
                              _close();
                            },
                            child: const Icon(Icons.call_end_rounded, color: Colors.white),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            if (video && callState.phase != CallPhase.incomingRinging && callState.isActive)
              Positioned(
                right: 16,
                top: 90,
                width: 112,
                height: 156,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: Container(
                    decoration: BoxDecoration(color: Colors.black87, border: Border.all(color: Colors.white24)),
                    child: RTCVideoView(
                      controller.localRenderer,
                      mirror: true,
                      objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _CallButton extends StatelessWidget {
  const _CallButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.active = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: label,
      child: Semantics(
        button: true,
        label: label,
        child: Material(
          color: active ? Colors.white : Colors.white24,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.all(13),
              child: Icon(icon, color: active ? Colors.black : Colors.white, size: 24),
            ),
          ),
        ),
      ),
    );
  }
}
