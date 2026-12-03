import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import 'engine/call_session.dart';
import 'engine/moq_engine.dart';
import 'models.dart';

/// Top level app services: settings persistence, the MoQ engine and the call
/// session, wired together for the UI.
class AppServices extends ChangeNotifier {
  late final MoqEngine engine;
  late final CallSession session;

  Settings settings = Settings(
    name: '',
    room: '',
    relayUrl: '',
    hostRelay: false,
  );
  String deviceId = '';
  bool connecting = false;
  bool joined = false;
  String? connectError;

  final List<String> logs = [];

  void _log(String message) {
    logs.add(message);
    if (logs.length > 200) logs.removeRange(0, logs.length - 200);
    debugPrint('moq_call: $message');
  }

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('settings');
    final firstRun = raw == null;
    if (raw != null) {
      settings = Settings.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    }
    // Default the PC (Windows) side to also hosting the LAN relay.
    if (firstRun && Platform.isWindows) {
      settings.hostRelay = true;
    }

    deviceId = prefs.getString('deviceId') ?? const Uuid().v4();
    await prefs.setString('deviceId', deviceId);

    engine = MoqEngine(log: _log);
    session = CallSession(engine: engine, deviceId: deviceId);
    session.onEnded = () {
      notifyListeners();
    };
    engine.onPeersChanged(() => notifyListeners());
    engine.onSignal = (path, message) {
      session.handleSignal(path, message);
    };
    notifyListeners();
  }

  Future<void> save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('settings', jsonEncode(settings.toJson()));
    notifyListeners();
  }

  Future<void> connectAndJoin() async {
    if (connecting || joined) return;
    connecting = true;
    connectError = null;
    notifyListeners();
    try {
      await save();
      await engine.connect(
        relayUrl: settings.relayUrl.trim(),
        hostRelay: settings.hostRelay,
      );
      await engine.join(room: settings.room.trim(), deviceId: deviceId);
      joined = true;
      _log('joined as ${settings.name} (device $deviceId)');
    } catch (e) {
      connectError = e.toString();
      try {
        await engine.disconnect();
      } catch (_) {}
      joined = false;
    } finally {
      connecting = false;
      notifyListeners();
    }
  }

  Future<void> leave() async {
    if (session.status != CallStatus.idle) {
      await session.hangUp();
    }
    try {
      await engine.disconnect();
    } catch (_) {}
    joined = false;
    notifyListeners();
  }
}
