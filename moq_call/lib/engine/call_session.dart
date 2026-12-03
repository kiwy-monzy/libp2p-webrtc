import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models.dart';
import 'moq_engine.dart';

/// The call state machine: invite -> accept -> active -> hangup, driven by
/// signaling frames from [MoqEngine] and user actions from the UI.
class CallSession extends ChangeNotifier {
  CallSession({required this.engine, required this.deviceId});

  final MoqEngine engine;
  final String deviceId;

  CallStatus status = CallStatus.idle;
  String? peerPath;
  String? peerName;
  String? callId;
  String? error;
  bool micMuted = false;
  bool videoOff = false;
  DateTime? startedAt;
  Timer? _dialTimeout;

  /// Invoked when a call ends, so the UI can navigate back home.
  void Function()? onEnded;

  void _set(CallStatus next, {String? error}) {
    status = next;
    this.error = error;
    notifyListeners();
  }

  /// Handle a signaling frame from [fromPath].
  Future<void> handleSignal(String fromPath, Map<String, dynamic> message) async {
    final type = SignalMessage.typeOf(message);
    final id = message['id'] as String? ?? '';
    switch (type) {
      case 'invite':
        if (status != CallStatus.idle) {
          await engine.sendSignal(fromPath, SignalMessage.busy(id: id));
          return;
        }
        peerPath = fromPath;
        peerName = message['name'] as String? ?? 'Unknown device';
        callId = id;
        _set(CallStatus.incoming);
      case 'accept':
        if (status == CallStatus.dialing && fromPath == peerPath) {
          _dialTimeout?.cancel();
          startedAt = DateTime.now();
          _set(CallStatus.active);
          await _beginMedia();
        }
      case 'reject':
        if (status == CallStatus.dialing && fromPath == peerPath) {
          _dialTimeout?.cancel();
          peerName = null;
          _set(CallStatus.ended, error: 'call rejected');
          _finish();
        }
      case 'busy':
        if (status == CallStatus.dialing && fromPath == peerPath) {
          _dialTimeout?.cancel();
          _set(CallStatus.ended, error: 'peer is busy');
          _finish();
        }
      case 'hangup':
        if (fromPath == peerPath &&
            (status == CallStatus.active ||
                status == CallStatus.dialing ||
                status == CallStatus.incoming)) {
          await _endLocally();
        }
    }
  }

  /// Start dialing the given peer.
  Future<void> invite(String path, String name) async {
    if (status != CallStatus.idle) return;
    peerPath = path;
    peerName = name;
    callId = '$deviceId-${DateTime.now().millisecondsSinceEpoch}';
    _set(CallStatus.dialing);
    await engine.sendSignal(path, SignalMessage.invite(id: callId!, name: name));
    _dialTimeout?.cancel();
    _dialTimeout = Timer(const Duration(seconds: 30), () {
      if (status == CallStatus.dialing) {
        _set(CallStatus.ended, error: 'no answer');
        _finish();
      }
    });
  }

  /// Accept an incoming call.
  Future<void> accept() async {
    if (status != CallStatus.incoming || callId == null) return;
    _set(CallStatus.active);
    startedAt = DateTime.now();
    await engine.sendSignal(
      peerPath!,
      SignalMessage.accept(id: callId!),
    );
    await _beginMedia();
  }

  /// Reject an incoming call.
  Future<void> reject() async {
    if (status != CallStatus.incoming || callId == null) return;
    await engine.sendSignal(peerPath!, SignalMessage.reject(id: callId!));
    peerPath = null;
    peerName = null;
    _set(CallStatus.idle);
  }

  /// Hang up the current call (or cancel a dialing one).
  Future<void> hangUp() async {
    final path = peerPath;
    final id = callId;
    if (path != null && id != null) {
      try {
        await engine.sendSignal(path, SignalMessage.hangUp(id: id));
      } catch (_) {}
    }
    await _endLocally();
  }

  Future<void> toggleMic() async {
    micMuted = !micMuted;
    await engine.setMicMuted(micMuted);
    notifyListeners();
  }

  void toggleVideo() {
    videoOff = !videoOff;
    engine.setVideoEnabled(!videoOff);
    notifyListeners();
  }

  Future<void> _beginMedia() async {
    try {
      await engine.startPublishing();
      await engine.startSubscribing(peerPath!);
    } catch (e) {
      error = 'media failed: $e';
      notifyListeners();
    }
  }

  Future<void> _endLocally() async {
    _dialTimeout?.cancel();
    _dialTimeout = null;
    try {
      await engine.stopMedia();
    } catch (_) {}
    peerPath = null;
    peerName = null;
    callId = null;
    micMuted = false;
    videoOff = false;
    startedAt = null;
    if (status != CallStatus.idle) {
      _set(CallStatus.ended);
      _finish();
    }
  }

  void _finish() {
    // Give the UI a moment to show the "ended" state, then reset to idle.
    Future.delayed(const Duration(seconds: 2), () {
      if (status == CallStatus.ended) {
        status = CallStatus.idle;
        error = null;
        notifyListeners();
        onEnded?.call();
      }
    });
  }

  @override
  void dispose() {
    _dialTimeout?.cancel();
    super.dispose();
  }
}
