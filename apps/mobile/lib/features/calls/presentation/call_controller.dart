import 'dart:async';
import 'package:flutter/foundation.dart';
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
    this.video = true,
    this.micMuted = false,
    this.cameraOff = false,
    this.speakerOn = true,
    this.durationSeconds = 0,
    this.error,
    this.endReason,
  });

  final CallPhase phase;
  final String? callId;
  final String? conversationId;
  final String? peerName;

  /// false for voice calls (microphone only).
  final bool video;
  final bool micMuted;
  final bool cameraOff;
  final bool speakerOn;
  final int durationSeconds;

  /// Something went wrong (permission denied, busy, connection failed).
  final String? error;

  /// Neutral explanation for an ended call ("Call declined", "No answer").
  final String? endReason;

  bool get isActive => phase != CallPhase.idle && phase != CallPhase.ended;

  CallSessionState copyWith({
    CallPhase? phase,
    String? callId,
    String? conversationId,
    String? peerName,
    bool? micMuted,
    bool? cameraOff,
    bool? speakerOn,
    int? durationSeconds,
  }) {
    return CallSessionState(
      phase: phase ?? this.phase,
      callId: callId ?? this.callId,
      conversationId: conversationId ?? this.conversationId,
      peerName: peerName ?? this.peerName,
      video: this.video,
      micMuted: micMuted ?? this.micMuted,
      cameraOff: cameraOff ?? this.cameraOff,
      speakerOn: speakerOn ?? this.speakerOn,
      durationSeconds: durationSeconds ?? this.durationSeconds,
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
  bool _everConnected = false;

  /// Signaling events are applied strictly in arrival order; WebRTC calls are
  /// asynchronous and must not interleave (offer before candidates, etc.).
  Future<void> _queue = Future.value();

  /// Remote ICE candidates that arrived before the remote description.
  final List<RTCIceCandidate> _pendingCandidates = [];
  bool _remoteDescriptionSet = false;

  SocketService get _socket => ref.read(socketServiceProvider);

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
    _socketSub = _socket.onRawEvent.listen((evt) {
      _queue = _queue.then((_) => _handleSignal(evt.event, evt.data)).catchError((Object e) {
        debugPrint('Call signaling error: ${e.runtimeType}');
      });
    });
  }

  Future<void> _handleSignal(String event, Map<String, dynamic> data) async {
    final callId = data['callId'] as String?;
    switch (event) {
      case 'call:incoming':
        if (state.isActive || callId == null) return;
        final callerProfile = data['callerProfile'] as Map<String, dynamic>?;
        _iceServers = _parseIce(data['iceServers']);
        _resetSignalingState();
        // Older apps do not send the flag and only make video calls.
        final video = data['video'] != false;
        state = CallSessionState(
          phase: CallPhase.incomingRinging,
          callId: callId,
          conversationId: data['conversationId'] as String?,
          peerName: (callerProfile?['displayName'] as String?) ?? 'Incoming call',
          video: video,
          speakerOn: video,
        );
      case 'call:accepted':
        if (callId != state.callId || state.phase != CallPhase.outgoingRinging) return;
        await _createAndSendOffer();
      case 'call:offer':
        if (callId != state.callId) return;
        await _handleRemoteOffer(Map<String, dynamic>.from(data['sdp'] as Map));
      case 'call:answer':
        if (callId != state.callId || _peerConnection == null) return;
        final sdp = Map<String, dynamic>.from(data['sdp'] as Map);
        await _peerConnection!.setRemoteDescription(
          RTCSessionDescription(sdp['sdp'] as String?, sdp['type'] as String?),
        );
        await _remoteDescriptionReady();
      case 'call:ice-candidate':
        if (callId != state.callId) return;
        final c = Map<String, dynamic>.from(data['candidate'] as Map);
        final candidate = RTCIceCandidate(
          c['candidate'] as String?,
          c['sdpMid'] as String?,
          (c['sdpMLineIndex'] as num?)?.toInt(),
        );
        if (_peerConnection == null || !_remoteDescriptionSet) {
          _pendingCandidates.add(candidate);
        } else {
          await _peerConnection!.addCandidate(candidate);
        }
      case 'call:rejected':
        if (callId != state.callId) return;
        await _finish(endReason: 'Call declined');
      case 'call:ended':
        if (callId != state.callId) return;
        await _finish(endReason: 'Call ended');
      case 'call:missed':
        if (callId != state.callId) return;
        await _finish(endReason: state.phase == CallPhase.outgoingRinging ? 'No answer' : 'Missed call');
      case 'call:handled-elsewhere':
        // Answered, declined or started on another device of this account.
        if (callId != state.callId || state.phase != CallPhase.incomingRinging) return;
        final action = data['action'] as String?;
        await _finish(endReason: action == 'accepted' ? 'Answered on another device' : 'Declined on another device');
    }
  }

  static List<Map<String, dynamic>> _parseIce(Object? raw) => (raw as List<dynamic>? ?? const [])
      .whereType<Map>()
      .map((e) => Map<String, dynamic>.from(e))
      .toList();

  void _resetSignalingState() {
    _pendingCandidates.clear();
    _remoteDescriptionSet = false;
    _everConnected = false;
  }

  Future<void> _remoteDescriptionReady() async {
    _remoteDescriptionSet = true;
    final pc = _peerConnection;
    if (pc == null) return;
    final pending = List<RTCIceCandidate>.of(_pendingCandidates);
    _pendingCandidates.clear();
    for (final c in pending) {
      await pc.addCandidate(c);
    }
  }

  /// Starts a video call, or a voice call with [video] false. Returns an
  /// error message, or null when ringing started.
  Future<String?> startCall({
    required String conversationId,
    required String peerName,
    bool video = true,
  }) async {
    if (state.isActive) return 'You are already in a call.';
    if (!_socket.isConnected) {
      return 'You are offline. Calls need a connection to the Vela server.';
    }
    _resetSignalingState();
    state = CallSessionState(
      phase: CallPhase.outgoingRinging,
      conversationId: conversationId,
      peerName: peerName,
      video: video,
      // Voice calls start on the earpiece like a phone call.
      speakerOn: video,
    );
    final mediaError = await _openLocalMedia(video: video);
    if (mediaError != null) {
      await _finish(error: mediaError);
      return mediaError;
    }
    if (state.phase != CallPhase.outgoingRinging) {
      // Hung up while the camera was starting.
      await _stopLocalStream();
      return null;
    }

    final ack = await _socket.emitWithAck('call:initiate', {'conversationId': conversationId, 'video': video});
    if (ack == null || ack['ok'] != true) {
      final error = (ack?['error'] as String?) ?? 'Unable to start the call. Check your connection.';
      await _finish(error: error);
      return error;
    }
    final callId = ack['callId'] as String?;
    if (state.phase != CallPhase.outgoingRinging || state.callId != null) {
      // Hung up while the call was being set up.
      await _stopLocalStream();
      if (callId != null) await _socket.emitWithAck('call:end', {'callId': callId});
      return null;
    }

    _iceServers = _parseIce(ack['iceServers']);
    state = state.copyWith(callId: callId);
    return null;
  }

  Future<void> acceptIncomingCall() async {
    final callId = state.callId;
    if (callId == null || state.phase != CallPhase.incomingRinging) return;
    _socket.alerts.dismiss(callId);
    state = state.copyWith(phase: CallPhase.connecting);
    final mediaError = await _openLocalMedia(video: state.video);
    if (mediaError != null) {
      // Tell the caller instead of leaving them ringing.
      await _socket.emitWithAck('call:reject', {'callId': callId});
      await _finish(error: mediaError);
      return;
    }
    bool cancelled() => state.callId != callId || state.phase != CallPhase.connecting;
    if (cancelled()) {
      // The caller hung up while the camera was starting.
      await _stopLocalStream();
      return;
    }
    await _setupPeerConnection(callId);
    if (cancelled()) {
      await _peerConnection?.close();
      _peerConnection = null;
      await _stopLocalStream();
      return;
    }
    final ack = await _socket.emitWithAck('call:accept', {'callId': callId});
    if (ack == null || ack['ok'] != true) {
      await _finish(error: (ack?['error'] as String?) ?? 'The call could not be answered.');
    }
  }

  Future<void> rejectIncomingCall() async {
    final callId = state.callId;
    if (callId != null) {
      _socket.alerts.dismiss(callId);
      await _socket.emitWithAck('call:reject', {'callId': callId});
    }
    await _finish(toIdle: true);
  }

  Future<void> endCall() async {
    final callId = state.callId;
    if (callId != null) {
      await _socket.emitWithAck('call:end', {'callId': callId});
    }
    await _finish(toIdle: true);
  }

  /// Opens the microphone (and the camera for video calls). Returns an error
  /// message on failure.
  Future<String?> _openLocalMedia({required bool video}) async {
    await _stopLocalStream();
    try {
      await _ensureRenderers();
      final stream = await navigator.mediaDevices.getUserMedia({
        'audio': true,
        'video': video ? {'facingMode': 'user'} : false,
      });
      _localStream = stream;
      localRenderer.srcObject = video ? stream : null;
      return null;
    } catch (_) {
      return video
          ? 'Vela needs camera and microphone access for video calls. Allow it in Android settings.'
          : 'Vela needs microphone access for voice calls. Allow it in Android settings.';
    }
  }

  Future<void> _setupPeerConnection(String callId) async {
    var ice = _iceServers;
    if (ice.isEmpty) {
      try {
        ice = await ref.read(callsRepositoryProvider).getIceServers();
      } catch (_) {
        ice = const [];
      }
    }

    final pc = await createPeerConnection({'iceServers': ice, 'sdpSemantics': 'unified-plan'});
    _peerConnection = pc;

    final stream = _localStream;
    if (stream != null) {
      for (final track in stream.getTracks()) {
        await pc.addTrack(track, stream);
      }
    }

    pc.onTrack = (RTCTrackEvent event) {
      if (event.streams.isNotEmpty) remoteRenderer.srcObject = event.streams.first;
    };

    pc.onIceCandidate = (RTCIceCandidate candidate) {
      if (candidate.candidate == null) return;
      _socket.emit('call:ice-candidate', {
        'callId': callId,
        'candidate': {
          'candidate': candidate.candidate,
          if (candidate.sdpMid != null) 'sdpMid': candidate.sdpMid,
          if (candidate.sdpMLineIndex != null) 'sdpMLineIndex': candidate.sdpMLineIndex,
        },
      });
    };

    pc.onIceConnectionState = (RTCIceConnectionState iceState) {
      if (state.callId != callId) return;
      switch (iceState) {
        case RTCIceConnectionState.RTCIceConnectionStateConnected:
        case RTCIceConnectionState.RTCIceConnectionStateCompleted:
          if (state.phase != CallPhase.connected) {
            if (!_everConnected) {
              _everConnected = true;
              _startDurationTimer();
              _applySpeaker(state.speakerOn);
            }
            state = state.copyWith(phase: CallPhase.connected);
          }
        case RTCIceConnectionState.RTCIceConnectionStateDisconnected:
          if (state.phase == CallPhase.connected) state = state.copyWith(phase: CallPhase.reconnecting);
        case RTCIceConnectionState.RTCIceConnectionStateFailed:
          final message = _everConnected
              ? 'The connection was lost.'
              : 'The call could not connect. Calls between different networks may need a TURN server (see the Vela docs).';
          _queue = _queue.then((_) async {
            await _socket.emitWithAck('call:end', {'callId': callId});
            await _finish(error: message);
          });
        default:
          break;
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
    _socket.emit('call:offer', {'callId': callId, 'sdp': {'type': offer.type, 'sdp': offer.sdp}});
  }

  Future<void> _handleRemoteOffer(Map<String, dynamic> sdp) async {
    final callId = state.callId;
    if (callId == null) return;
    if (_peerConnection == null) await _setupPeerConnection(callId);
    await _peerConnection!.setRemoteDescription(
      RTCSessionDescription(sdp['sdp'] as String?, sdp['type'] as String?),
    );
    await _remoteDescriptionReady();
    final answer = await _peerConnection!.createAnswer();
    await _peerConnection!.setLocalDescription(answer);
    _socket.emit('call:answer', {'callId': callId, 'sdp': {'type': answer.type, 'sdp': answer.sdp}});
  }

  void toggleMute() {
    final nextMuted = !state.micMuted;
    for (final t in _localStream?.getAudioTracks() ?? const <MediaStreamTrack>[]) {
      t.enabled = !nextMuted;
    }
    state = state.copyWith(micMuted: nextMuted);
  }

  void toggleCamera() {
    final nextOff = !state.cameraOff;
    for (final t in _localStream?.getVideoTracks() ?? const <MediaStreamTrack>[]) {
      t.enabled = !nextOff;
    }
    state = state.copyWith(cameraOff: nextOff);
  }

  void toggleSpeaker() {
    final next = !state.speakerOn;
    _applySpeaker(next);
    state = state.copyWith(speakerOn: next);
  }

  void _applySpeaker(bool on) {
    Helper.setSpeakerphoneOn(on).catchError((Object _) {});
  }

  Future<void> switchCamera() async {
    final videoTracks = _localStream?.getVideoTracks() ?? const <MediaStreamTrack>[];
    if (videoTracks.isNotEmpty) {
      try {
        await Helper.switchCamera(videoTracks.first);
      } catch (_) {
        // Single-camera device.
      }
    }
  }

  void _startDurationTimer() {
    _durationTimer?.cancel();
    _durationTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (state.phase == CallPhase.connected || state.phase == CallPhase.reconnecting) {
        state = state.copyWith(durationSeconds: state.durationSeconds + 1);
      }
    });
  }

  Future<void> _stopLocalStream() async {
    final stream = _localStream;
    _localStream = null;
    if (stream == null) return;
    // Stop tracks first so the camera light turns off immediately.
    for (final track in stream.getTracks()) {
      try {
        await track.stop();
      } catch (_) {}
    }
    try {
      await stream.dispose();
    } catch (_) {}
  }

  Future<void> _finish({String? error, String? endReason, bool toIdle = false}) async {
    final previous = state;
    if (previous.callId != null) _socket.alerts.dismiss(previous.callId!);
    _durationTimer?.cancel();
    _durationTimer = null;
    final pc = _peerConnection;
    _peerConnection = null;
    try {
      await pc?.close();
    } catch (_) {}
    await _stopLocalStream();
    if (_renderersInitialized) {
      localRenderer.srcObject = null;
      remoteRenderer.srcObject = null;
    }
    _resetSignalingState();
    state = toIdle
        ? const CallSessionState()
        : CallSessionState(
            phase: CallPhase.ended,
            peerName: previous.peerName,
            conversationId: previous.conversationId,
            video: previous.video,
            durationSeconds: previous.durationSeconds,
            error: error,
            endReason: endReason,
          );
  }

  void resetToIdle() {
    if (state.phase == CallPhase.ended) state = const CallSessionState();
  }

  void _cleanupAll() {
    _socketSub?.cancel();
    _durationTimer?.cancel();
    _peerConnection?.close();
    final stream = _localStream;
    if (stream != null) {
      for (final t in stream.getTracks()) {
        t.stop();
      }
      stream.dispose();
    }
    if (_renderersInitialized) {
      localRenderer.dispose();
      remoteRenderer.dispose();
    }
  }
}

final callControllerProvider = NotifierProvider<CallController, CallSessionState>(
  CallController.new,
);
