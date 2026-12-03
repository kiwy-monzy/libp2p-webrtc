import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_soloud/flutter_soloud.dart';
import 'package:moq_api/moq_api.dart';
import 'package:record/record.dart';

import 'convert.dart';

int _nowUs() => DateTime.now().microsecondsSinceEpoch;

/// Captures the microphone (16-bit mono PCM via `record`) and feeds exact
/// 20 ms frames into a MoQ audio track; the native encoder produces Opus.
class AudioPublisher {
  AudioPublisher({required this.producer});

  final MoqAudioProducer producer;
  final AudioRecorder _recorder = AudioRecorder();
  final AudioChunker _chunker = AudioChunker();
  StreamSubscription<Uint8List>? _sub;

  Future<void> start() async {
    if (!await _recorder.hasPermission()) {
      throw StateError('microphone permission denied');
    }
    final stream = await _recorder.startStream(
      const RecordConfig(
        encoder: AudioEncoder.pcm16bits,
        sampleRate: 48000,
        numChannels: 1,
        echoCancel: true,
        noiseSuppress: true,
        autoGain: true,
      ),
    );
    _sub = stream.listen((chunk) {
      _chunker.add(chunk);
      // Drain every complete 20 ms frame that has accumulated.
      while (true) {
        final frame = _chunker.take();
        if (frame == null) break;
        try {
          producer.write(frame: MoqAudioFrame(timestampUs: _nowUs(), data: frame));
        } on MoqException {
          // The producer closed; the loop ends via stop().
          break;
        }
      }
    });
  }

  Future<void> pause() => _recorder.pause();

  Future<void> resume() => _recorder.resume();

  Future<void> stop() async {
    await _sub?.cancel();
    _sub = null;
    _chunker.clear();
    try {
      await _recorder.stop();
    } catch (_) {}
    try {
      await _recorder.dispose();
    } catch (_) {}
    try {
      producer.finish();
    } catch (_) {}
  }
}

/// Plays decoded remote PCM (48 kHz mono f32) through a SoLoud real-time
/// mixer stream - the low-latency path for voice frames.
class AudioPlayer {
  RealtimeStreamHandle? _stream;

  Future<void> start() async {
    final so = SoLoud.instance;
    await so.init(sampleRate: 48000);
    _stream = so.setRealtimeStream(
      sampleRate: 48000,
      channels: Channels.mono,
      format: BufferType.f32le,
      bufferFrames: 8192,
    );
    final handle = so.play(_stream!.source);
    _stream!.bindActiveVoice(handle);
  }

  void push(Float32List samples) {
    final stream = _stream;
    if (stream == null) return;
    try {
      stream.pushFloat32(samples);
    } catch (_) {
      // Ring full: drop rather than block the decode loop.
    }
  }

  Future<void> stop() async {
    final stream = _stream;
    _stream = null;
    if (stream != null) {
      try {
        await SoLoud.instance.disposeSource(stream.source);
      } catch (_) {}
    }
  }
}
