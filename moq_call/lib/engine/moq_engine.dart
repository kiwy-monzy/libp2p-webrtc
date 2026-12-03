import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:moq_api/moq_api.dart';

import 'audio_pipeline.dart';
import 'video_pipeline.dart';

int _nowUs() => DateTime.now().microsecondsSinceEpoch;

/// The Media-over-QUIC engine: hosts or connects to a relay, publishes the
/// device's broadcast (signal track + mic/camera renditions), watches room
/// announcements for presence, exchanges JSON signaling frames, and drives
/// the remote media decode loops.
class MoqEngine {
  MoqEngine({required this.log});

  final void Function(String message) log;

  Moq? _moq;
  Server? _relay;
  BroadcastProducer? _broadcast;
  TrackProducer? _signalOut;
  String? _myPath;
  String? _room;

  StreamSubscription<AnnounceUpdate>? _announceSub;
  final Map<String, MoqTrackConsumer> _signalWatchers = {};
  final List<void Function()> _peerListeners = [];

  /// Callback invoked for every signaling frame received from a peer.
  void Function(String peerPath, Map<String, dynamic> message)? onSignal;

  /// Online peers in the joined room, path -> online (values are always true;
  /// absence means offline).
  final Map<String, bool> peers = {};

  /// The latest decoded remote video frame, for the call screen to render.
  final ValueNotifier<ui.Image?> remoteVideo = ValueNotifier<ui.Image?>(null);

  /// The local camera controller while publishing (null otherwise).
  CameraController? localCamera;

  // Media handles.
  AudioPublisher? _audioPub;
  VideoPublisher? _videoPub;
  AudioPlayer? _audioPlayer;
  MoqAudioConsumer? _remoteAudio;
  MoqVideoConsumer? _remoteVideo;

  bool get connected => _moq != null;
  String? get myPath => _myPath;

  /// Connect to a relay. When [hostRelay] is true, a relay is started in this
  /// process first and the URL may be left empty to dial it locally.
  Future<void> connect({
    required String relayUrl,
    required bool hostRelay,
    int relayPort = 4443,
  }) async {
    if (_moq != null) return;
    if (hostRelay) {
      _relay = await Server.listen(
        options: ListenOptions(
          bind: '0.0.0.0:$relayPort',
          tlsGenerate: const ['localhost'],
        ),
      );
      log('relay listening on 0.0.0.0:$relayPort');
    }
    final url = hostRelay && relayUrl.isEmpty
        ? 'https://127.0.0.1:$relayPort'
        : relayUrl;
    _moq = await Moq.connect(
      url,
      options: const ConnectOptions(tlsVerify: false, reconnect: true),
    );
    log('connected to $url');
  }

  /// Announce this device's broadcast under `call/<room>/<deviceId>` and open
  /// its `signal` track. Starts listening for room announcements.
  Future<void> join({required String room, required String deviceId}) async {
    final moq = _moq;
    if (moq == null) throw StateError('not connected');
    _room = room;
    _myPath = 'call/$room/$deviceId';

    final broadcast = moq.createBroadcast(_myPath!);
    _broadcast = broadcast;
    broadcast.announce(route: MoqRoute());
    _signalOut = broadcast.publishTrack(name: 'signal', info: null);

    _announceSub = moq
        .announcements(options: AnnounceOptions(prefix: 'call/$room/'))
        .listen((update) {
      final path = update.prefix();
      if (path == _myPath || !path.startsWith('call/$room/')) return;
      if (update.active()) {
        peers[path] = true;
        _watchSignals(path);
      } else {
        peers.remove(path);
        _signalWatchers.remove(path)?.cancel();
      }
      for (final listener in List.of(_peerListeners)) {
        listener();
      }
      log('peer ${update.active() ? '+' : '-'} $path');
    });
    log('joined room $room as $_myPath');
  }

  void onPeersChanged(void Function() listener) => _peerListeners.add(listener);

  Future<void> _watchSignals(String peerPath) async {
    if (_signalWatchers.containsKey(peerPath) || _moq == null) return;
    try {
      final broadcast = await _moq!.requestBroadcast(peerPath);
      final track = await broadcast.subscribeTrack(name: 'signal', subscription: null);
      _signalWatchers[peerPath] = track;
      unawaited(() async* {}());
      unawaited(_signalLoop(peerPath, track));
    } catch (e) {
      log('failed to watch $peerPath: $e');
    }
  }

  Future<void> _signalLoop(String peerPath, MoqTrackConsumer track) async {
    while (true) {
      final MoqFrame? frame;
      try {
        frame = await track.readFrame();
      } catch (e) {
        log('signal read from $peerPath failed: $e');
        break;
      }
      if (frame == null) break;
      try {
        final message =
            jsonDecode(utf8.decode(frame.payload)) as Map<String, dynamic>;
        onSignal?.call(peerPath, message);
      } catch (e) {
        log('malformed signal frame: $e');
      }
    }
    _signalWatchers.remove(peerPath);
    log('signal stream from $peerPath ended');
  }

  /// Send one JSON signaling frame to [peerPath] on its `signal` track.
  Future<void> sendSignal(String peerPath, Map<String, dynamic> message) async {
    final track = _signalOut;
    if (track == null) return;
    final group = track.appendGroup();
    group.writeFrame(
      frame: MoqFrame(
        payload: Uint8List.fromList(utf8.encode(jsonEncode(message))),
        timestampUs: _nowUs(),
      ),
    );
    group.finish();
    log('signal ${message['t']} -> $peerPath');
  }

  /// Start publishing mic + camera on our broadcast and open an Opus encoder.
  Future<void> startPublishing({
    void Function(CameraController controller)? onLocalCamera,
  }) async {
    final broadcast = _broadcast;
    if (broadcast == null) throw StateError('not joined');

    final audio = broadcast.encodeAudio(
      name: 'mic',
      input: MoqAudioEncoderInput(
        format: MoqAudioSampleFormat.s16,
        sampleRate: 48000,
        channels: 1,
      ),
      output: MoqAudioEncoderOutput(
        codec: MoqAudioCodec.opus(),
        sampleRate: null,
        channels: null,
        bitrate: null,
        frameDurationUs: 20000,
      ),
      bandwidth: null,
    );
    _audioPub = AudioPublisher(producer: audio);
    await _audioPub!.start();

    _videoPub = VideoPublisher(openProducer: _openVideoProducer);
    await _videoPub!.start(onController: (controller) {
      localCamera = controller;
      onLocalCamera?.call(controller);
    });
  }

  MoqVideoProducer _openVideoProducer(
    int width,
    int height,
    MoqVideoPixelFormat format,
  ) {
    final producer = _broadcast!.encodeVideo(
      input: MoqVideoEncoderInput(
        format: format,
        width: width,
        height: height,
        framerate: 30,
      ),
      output: MoqVideoEncoderOutput(
        codec: MoqVideoCodec.h264,
        track: 'camera',
        bitrate: 1500000,
        gop: 30,
        kind: MoqVideoEncoderKind.auto,
      ),
      bandwidth: null,
    );
    log('video producer opened ${width}x$height ${format.name}');
    return producer;
  }

  Future<void> setMicMuted(bool muted) async {
    final pub = _audioPub;
    if (pub == null) return;
    try {
      if (muted) {
        await pub.pause();
      } else {
        await pub.resume();
      }
    } catch (e) {
      log('mic toggle failed: $e');
    }
  }

  void setVideoEnabled(bool enabled) {
    _videoPub?.enabled = enabled;
  }

  /// Subscribe to the peer's broadcast: wait for its catalog to expose the
  /// `camera` and `mic` renditions, then decode both.
  Future<void> startSubscribing(String peerPath) async {
    final moq = _moq;
    if (moq == null) throw StateError('not connected');

    final broadcast = await moq.requestBroadcast(peerPath);
    final catalog = await broadcast.subscribeCatalog();

    MoqCatalog? snapshot;
    for (var attempt = 0; attempt < 30; attempt++) {
      final update = await catalog.next().timeout(
        const Duration(seconds: 10),
        onTimeout: () => null,
      );
      if (update == null) break;
      if (update.video.containsKey('camera') && update.audio.containsKey('mic')) {
        snapshot = update;
        break;
      }
    }
    if (snapshot == null) {
      throw StateError('peer did not publish media renditions in time');
    }

    final audioConsumer = await broadcast.decodeAudio(
      name: 'mic',
      catalogAudio: snapshot.audio['mic']!,
      output: MoqAudioDecoderOutput(
        format: MoqAudioSampleFormat.f32,
        sampleRate: 48000,
        channels: 1,
        maxAgeUs: 150000,
      ),
    );
    _remoteAudio = audioConsumer;

    _audioPlayer = AudioPlayer();
    await _audioPlayer!.start();
    unawaited(_audioLoop(audioConsumer));

    final videoConsumer = await broadcast.decodeVideo(
      name: 'camera',
      catalogVideo: snapshot.video['camera']!,
      output: MoqVideoDecoderOutput(
        format: MoqVideoPixelFormat.rgba,
        resize: null,
        maxAgeUs: 200000,
      ),
    );
    _remoteVideo = videoConsumer;
    unawaited(_videoLoop(videoConsumer));
    log('subscribed to peer media');
  }

  Future<void> _audioLoop(MoqAudioConsumer consumer) async {
    while (true) {
      final MoqAudioFrame? frame;
      try {
        frame = await consumer.next();
      } catch (_) {
        break;
      }
      if (frame == null) break;
      final data = frame.data;
      if (data.lengthInBytes < 4) continue;
      final samples = Float32List.view(
        data.buffer,
        data.offsetInBytes,
        data.lengthInBytes ~/ 4,
      );
      _audioPlayer?.push(samples);
    }
  }

  Future<void> _videoLoop(MoqVideoConsumer consumer) async {
    ui.Image? pending;
    while (true) {
      final MoqVideoDecodedFrame? frame;
      try {
        frame = await consumer.next();
      } catch (_) {
        break;
      }
      if (frame == null) break;
      final image = await _frameToImage(frame);
      if (image != null) {
        final previous = pending;
        pending = image;
        remoteVideo.value = image;
        // Dispose the previous frame only after the new one has painted.
        if (previous != null) {
          Future.delayed(
            const Duration(milliseconds: 250),
            () => previous.dispose(),
          );
        }
      }
    }
  }

  Future<ui.Image?> _frameToImage(MoqVideoDecodedFrame frame) async {
    try {
      final buffer = await ui.ImmutableBuffer.fromUint8List(frame.data);
      final descriptor = ui.ImageDescriptor.raw(
        buffer,
        width: frame.width,
        height: frame.height,
        pixelFormat: ui.PixelFormat.rgba8888,
      );
      final codec = await descriptor.instantiateCodec();
      final frameInfo = await codec.getNextFrame();
      codec.dispose();
      descriptor.dispose();
      buffer.dispose();
      return frameInfo.image;
    } catch (e) {
      log('frame render failed: $e');
      return null;
    }
  }

  /// Stop all media publishing and subscribing.
  Future<void> stopMedia() async {
    await _videoPub?.stop();
    _videoPub = null;
    await _audioPub?.stop();
    _audioPub = null;

    _remoteAudio?.cancel();
    _remoteAudio = null;
    _remoteVideo?.cancel();
    _remoteVideo = null;

    await _audioPlayer?.stop();
    _audioPlayer = null;
    localCamera = null;
    remoteVideo.value = null;
  }

  /// Tear down the whole session (relay, connection, announcements).
  Future<void> disconnect() async {
    await stopMedia();
    for (final watcher in _signalWatchers.values) {
      watcher.cancel();
    }
    _signalWatchers.clear();
    await _announceSub?.cancel();
    _announceSub = null;
    try {
      _broadcast?.unannounce();
    } catch (_) {}
    _broadcast = null;
    try {
      _moq?.close();
    } catch (_) {}
    _moq = null;
    try {
      _relay?.close();
    } catch (_) {}
    _relay = null;
    peers.clear();
    _room = null;
    _myPath = null;
  }
}
