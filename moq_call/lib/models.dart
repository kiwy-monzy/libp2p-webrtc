import 'dart:convert';

/// Persisted user settings.
class Settings {
  Settings({
    required this.name,
    required this.room,
    required this.relayUrl,
    required this.hostRelay,
  });

  /// Display name shown in call invitations.
  String name;

  /// Room code both devices join; broadcast paths are `call/<room>/<deviceId>`.
  String room;

  /// Relay URL to connect to. Empty means "the locally hosted relay".
  String relayUrl;

  /// Whether this device also runs a MoQ relay in-process (the PC side).
  bool hostRelay;

  Map<String, dynamic> toJson() => {
    'name': name,
    'room': room,
    'relayUrl': relayUrl,
    'hostRelay': hostRelay,
  };

  factory Settings.fromJson(Map<String, dynamic> json) => Settings(
    name: json['name'] as String? ?? '',
    room: json['room'] as String? ?? '',
    relayUrl: json['relayUrl'] as String? ?? '',
    hostRelay: json['hostRelay'] as bool? ?? false,
  );
}

/// Lifecycle of a call.
enum CallStatus { idle, dialing, incoming, active, ended }

/// JSON signaling frames exchanged on the `signal` track.
class SignalMessage {
  static Map<String, dynamic> invite({required String id, required String name}) =>
      {'t': 'invite', 'id': id, 'name': name};

  static Map<String, dynamic> accept({required String id}) => {'t': 'accept', 'id': id};

  static Map<String, dynamic> reject({required String id}) => {'t': 'reject', 'id': id};

  static Map<String, dynamic> busy({required String id}) => {'t': 'busy', 'id': id};

  static Map<String, dynamic> hangUp({required String id}) => {'t': 'hangup', 'id': id};

  static String? typeOf(Map<String, dynamic> msg) => msg['t'] as String?;
}
