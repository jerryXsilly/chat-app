import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:go_router/go_router.dart';
import '../../../core/theme/vela_theme.dart';
import 'call_controller.dart';

class VideoCallScreen extends ConsumerWidget {
  const VideoCallScreen({super.key});

  String _formatDuration(int seconds) {
    final mins = (seconds ~/ 60).toString().padLeft(2, '0');
    final secs = (seconds % 60).toString().padLeft(2, '0');
    return '$mins:$secs';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final callState = ref.watch(callControllerProvider);
    final controller = ref.read(callControllerProvider.notifier);

    if (callState.phase == CallPhase.ended) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        controller.resetToIdle();
        if (context.canPop()) context.pop();
      });
    }

    final statusLabel = switch (callState.phase) {
      CallPhase.outgoingRinging => 'Calling...',
      CallPhase.incomingRinging => 'Incoming video call',
      CallPhase.connecting => 'Connecting...',
      CallPhase.connected => _formatDuration(callState.durationSeconds),
      CallPhase.reconnecting => 'Reconnecting...',
      CallPhase.ended => 'Call ended',
      CallPhase.idle => '',
    };

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          RTCVideoView(
            controller.remoteRenderer,
            objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
          ),
          if (callState.phase != CallPhase.connected)
            Container(color: Colors.black54),
          SafeArea(
            child: Column(
              children: [
                const SizedBox(height: 18),
                Text(
                  callState.peerName ?? 'Video Call',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 24,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 6),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.white12,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Text(
                    statusLabel,
                    style: const TextStyle(color: Colors.white, fontSize: 13),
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
                          backgroundColor: VelaColors.danger,
                          onPressed: () async {
                            await controller.rejectIncomingCall();
                            if (context.mounted && context.canPop()) context.pop();
                          },
                          child: const Icon(Icons.call_end_rounded, color: Colors.white),
                        ),
                        FloatingActionButton.large(
                          heroTag: 'accept_call',
                          backgroundColor: VelaColors.vaultShield,
                          onPressed: controller.acceptIncomingCall,
                          child: const Icon(Icons.videocam_rounded, color: Colors.white),
                        ),
                      ],
                    ),
                  )
                else
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        _CallButton(
                          icon: callState.micMuted
                              ? Icons.mic_off_rounded
                              : Icons.mic_rounded,
                          active: callState.micMuted,
                          onTap: controller.toggleMute,
                        ),
                        _CallButton(
                          icon: callState.cameraOff
                              ? Icons.videocam_off_rounded
                              : Icons.videocam_rounded,
                          active: callState.cameraOff,
                          onTap: controller.toggleCamera,
                        ),
                        _CallButton(
                          icon: Icons.cameraswitch_rounded,
                          onTap: controller.switchCamera,
                        ),
                        FloatingActionButton(
                          heroTag: 'end_call',
                          backgroundColor: VelaColors.danger,
                          onPressed: () async {
                            await controller.endCall();
                            if (context.mounted && context.canPop()) context.pop();
                          },
                          child: const Icon(Icons.call_end_rounded, color: Colors.white),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          if (callState.phase != CallPhase.incomingRinging)
            Positioned(
              right: 16,
              top: 90,
              width: 112,
              height: 156,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: Container(
                  decoration: BoxDecoration(
                    color: Colors.black87,
                    border: Border.all(color: Colors.white24),
                  ),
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
    );
  }
}

class _CallButton extends StatelessWidget {
  const _CallButton({
    required this.icon,
    required this.onTap,
    this.active = false,
  });

  final IconData icon;
  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: active ? Colors.white : Colors.white24,
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Icon(
            icon,
            color: active ? Colors.black : Colors.white,
            size: 26,
          ),
        ),
      ),
    );
  }
}
