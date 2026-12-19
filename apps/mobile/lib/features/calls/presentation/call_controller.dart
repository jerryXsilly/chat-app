import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import '../../../core/network/socket_service.dart';
import '../data/calls_repository.dart';

enum CallPhase {
  idle,
  outgoingRinging,
  incomingRinging,
  connecting,
  connected,
  reconnecting,
  ended,
}

class CallSessionState {
  const CallSessionState({
    this.phase = CallPhase.idle,
    this.callId,
    this.conversationId,
    this.peerName,
    this.micMuted = false,
    this.cameraOff = false,
    this.durationSeconds = 0,
    this.error,
  });

  final CallPhase phase;
  final String? callId;
  final String? conversationId;
  final String? peerName;
  final bool micMuted;
  final bool cameraOff;
  final int durationSeconds;
  final String? error;

  CallSessionState copyWith({
    CallPhase? phase,
    String? callId,
    String? conversationId,
    String? peerName,
    bool? micMuted,
    bool? cameraOff,
    int? durationSeconds,
    String? error,
  }) {
    return CallSessionState(
      phase: phase ?? this.phase,
      callId: callId ?? this.callId,
      conversationId: conversationId ?? this.conversationId,
      peerName: peerName ?? this.peerName,
      micMuted: micMuted ?? this.micMuted,
      cameraOff: cameraOff ?? this.cameraOff,
      durationSeconds: durationSeconds ?? this.durationSeconds,
      error: error,
    );
  }
}

class CallController extends Notifier<CallSessionState> {
  final RTCVideoRenderer localRenderer = RTCVideoRenderer();
  final RTCVideoRenderer remoteRenderer = RTCVideoRenderer();

  RTCPeerConnection? _peerConnection;
  MediaStream? _localStream;
  List<Map<String, dynamic>> _iceServers = const [];
  StreamSubscription<({String event, Map<String, dynamic> data})>? _socketSub;
  Timer? _durationTimer;
  bool _renderersInitialized = false;

  @override
  CallSessionState build() {
    ref.onDispose(_cleanupAll);
    _listenSignaling();
    return const CallSessionState();
  }

  Future<void> _ensureRenderers() async {
    if (_renderersInitialized) return;
    await localRenderer.initialize();
    await remoteRenderer.initialize();
    _renderersInitialized = true;
  }

  void _listenSignaling() {
    _socketSub?.cancel();
    _socketSub = ref.read(socketServiceProvider).onRawEvent.listen((evt) async {
      final data = evt.data;
      switch (evt.event) {
        case 'call:incoming':
          if (state.phase != CallPhase.idle) return;
          final callerProfile = data['callerProfile'] as Map<String, dynamic>?;
          _iceServers = (data['iceServers'] as List<dynamic>? ?? const [])
              .map((e) => Map<String, dynamic>.from(e as Map))
              .toList();
          state = CallSessionState(
            phase: CallPhase.incomingRinging,
            callId: data['callId'] as String?,
            conversationId: data['conversationId'] as String?,
            peerName: (callerProfile?['displayName'] as String?) ?? 'Incoming Call',
          );
        case 'call:accepted':
          if (data['callId'] != state.callId) return;
          await _createAndSendOffer();
        case 'call:offer':
          if (data['callId'] != state.callId) return;
          await _handleRemoteOffer(Map<String, dynamic>.from(data['sdp'] as Map));
        case 'call:answer':
          if (data['callId'] != state.callId) return;
          final sdp = Map<String, dynamic>.from(data['sdp'] as Map);
          await _peerConnection?.setRemoteDescription(
            RTCSessionDescription(sdp['sdp'] as String?, sdp['type'] as String?),
          );
        case 'call:ice-candidate':
          if (data['callId'] != state.callId) return;
          final c = Map<String, dynamic>.from(data['candidate'] as Map);
          await _peerConnection?.addCandidate(
            RTCIceCandidate(
              c['candidate'] as String?,
              c['sdpMid'] as String?,
              c['sdpMLineIndex'] as int?,
            ),
          );
        case 'call:rejected':
        case 'call:ended':
        case 'call:missed':
          if (data['callId'] == state.callId) {
            await _teardownMedia(nextPhase: CallPhase.ended);
          }
      }
    });
  }

  Future<void> startCall({
    required String conversationId,
    required String peerName,
  }) async {
    await _ensureRenderers();
    await _openLocalMedia();

    final ack = await ref.read(socketServiceProvider).emitWithAck(
      'call:initiate',
      {'conversationId': conversationId},
    );

    if (ack == null || ack['ok'] != true) {
      await _teardownMedia(
        nextPhase: CallPhase.ended,
        error: (ack?['error'] as String?) ?? 'Unable to start call',
      );
      return;
    }

    _iceServers = (ack['iceServers'] as List<dynamic>? ?? const [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();

    state = CallSessionState(
      phase: CallPhase.outgoingRinging,
      callId: ack['callId'] as String?,
      conversationId: conversationId,
      peerName: peerName,
    );
  }

  Future<void> acceptIncomingCall() async {
    final callId = state.callId;
    if (callId == null) return;
    await _ensureRenderers();
    await _openLocalMedia();
    await _setupPeerConnection(callId);

    state = state.copyWith(phase: CallPhase.connecting);
    await ref.read(socketServiceProvider).emitWithAck('call:accept', {'callId': callId});
  }

  Future<void> rejectIncomingCall() async {
    final callId = state.callId;
    if (callId != null) {
      await ref.read(socketServiceProvider).emitWithAck('call:reject', {'callId': callId});
    }
    await _teardownMedia(nextPhase: CallPhase.idle);
  }

  Future<void> endCall() async {
    final callId = state.callId;
    if (callId != null) {
      await ref.read(socketServiceProvider).emitWithAck('call:end', {'callId': callId});
    }
    await _teardownMedia(nextPhase: CallPhase.idle);
  }

  Future<void> _openLocalMedia() async {
    _localStream?.dispose();
    _localStream = await navigator.mediaDevices.getUserMedia({
      'audio': true,
      'video': {'facingMode': 'user'},
    });
    localRenderer.srcObject = _localStream;
  }

  Future<void> _setupPeerConnection(String callId) async {
    final ice = _iceServers.isNotEmpty
        ? _iceServers
        : await ref.read(callsRepositoryProvider).getIceServers();

    _peerConnection = await createPeerConnection({'iceServers': ice});

    final stream = _localStream;
    if (stream != null) {
      for (final track in stream.getTracks()) {
        await _peerConnection!.addTrack(track, stream);
      }
    }

    _peerConnection!.onTrack = (RTCTrackEvent event) {
      if (event.streams.isNotEmpty) {
        remoteRenderer.srcObject = event.streams.first;
      }
    };

    _peerConnection!.onIceCandidate = (RTCIceCandidate candidate) {
      if (candidate.candidate == null) return;
      ref.read(socketServiceProvider).emit('call:ice-candidate', {
        'callId': callId,
        'candidate': candidate.toMap(),
      });
    };

    _peerConnection!.onIceConnectionState = (RTCIceConnectionState iceState) {
      if (iceState == RTCIceConnectionState.RTCIceConnectionStateConnected ||
          iceState == RTCIceConnectionState.RTCIceConnectionStateCompleted) {
        _startDurationTimer();
        state = state.copyWith(phase: CallPhase.connected);
      } else if (iceState == RTCIceConnectionState.RTCIceConnectionStateDisconnected) {
        state = state.copyWith(phase: CallPhase.reconnecting);
      } else if (iceState == RTCIceConnectionState.RTCIceConnectionStateFailed) {
        _teardownMedia(nextPhase: CallPhase.ended, error: 'Connection lost');
      }
    };
  }

  Future<void> _createAndSendOffer() async {
    final callId = state.callId;
    if (callId == null) return;
    state = state.copyWith(phase: CallPhase.connecting);
    await _setupPeerConnection(callId);
    final offer = await _peerConnection!.createOffer();
    await _peerConnection!.setLocalDescription(offer);
    ref.read(socketServiceProvider).emit('call:offer', {
      'callId': callId,
      'sdp': offer.toMap(),
    });
  }

  Future<void> _handleRemoteOffer(Map<String, dynamic> sdp) async {
    final callId = state.callId;
    if (callId == null) return;
    if (_peerConnection == null) {
      await _setupPeerConnection(callId);
    }
    await _peerConnection!.setRemoteDescription(
      RTCSessionDescription(sdp['sdp'] as String?, sdp['type'] as String?),
    );
    final answer = await _peerConnection!.createAnswer();
    await _peerConnection!.setLocalDescription(answer);
    ref.read(socketServiceProvider).emit('call:answer', {
      'callId': callId,
      'sdp': answer.toMap(),
    });
  }

  void toggleMute() {
    final audioTracks = _localStream?.getAudioTracks() ?? const [];
    final nextMuted = !state.micMuted;
    for (final t in audioTracks) {
      t.enabled = !nextMuted;
    }
    state = state.copyWith(micMuted: nextMuted);
  }

  void toggleCamera() {
    final videoTracks = _localStream?.getVideoTracks() ?? const [];
    final nextOff = !state.cameraOff;
    for (final t in videoTracks) {
      t.enabled = !nextOff;
    }
    state = state.copyWith(cameraOff: nextOff);
  }

  Future<void> switchCamera() async {
    final videoTracks = _localStream?.getVideoTracks() ?? const [];
    if (videoTracks.isNotEmpty) {
      await Helper.switchCamera(videoTracks.first);
    }
  }

  void _startDurationTimer() {
    _durationTimer?.cancel();
    _durationTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      state = state.copyWith(durationSeconds: state.durationSeconds + 1);
    });
  }

  Future<void> _teardownMedia({required CallPhase nextPhase, String? error}) async {
    _durationTimer?.cancel();
    _durationTimer = null;
    await _peerConnection?.close();
    _peerConnection = null;
    await _localStream?.dispose();
    _localStream = null;
    localRenderer.srcObject = null;
    remoteRenderer.srcObject = null;
    state = CallSessionState(phase: nextPhase, error: error);
  }

  void resetToIdle() {
    state = const CallSessionState();
  }

  void _cleanupAll() {
    _socketSub?.cancel();
    _durationTimer?.cancel();
    _peerConnection?.close();
    _localStream?.dispose();
    if (_renderersInitialized) {
      localRenderer.dispose();
      remoteRenderer.dispose();
    }
  }
}

final callControllerProvider = NotifierProvider<CallController, CallSessionState>(
  CallController.new,
);
