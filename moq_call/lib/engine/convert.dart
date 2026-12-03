import 'dart:typed_data';

import 'package:camera/camera.dart';

/// Convert an Android `YUV420_888` camera frame into tightly packed I420
/// (`width * height * 3 / 2` bytes), honoring per-plane row/pixel strides.
///
/// The output is cropped to even dimensions because the MoQ video encoder
/// requires even width and height (I420 chroma is subsampled 2x2).
Uint8List yuv420ToI420(CameraImage image) {
  final outW = image.width & ~1;
  final outH = image.height & ~1;
  final ySize = outW * outH;
  final uvW = outW ~/ 2;
  final uvH = outH ~/ 2;
  final out = Uint8List(ySize + uvW * uvH * 2);

  final yPlane = image.planes[0];
  final uPlane = image.planes[1];
  final vPlane = image.planes[2];

  // Luma: copy row by row (row stride may exceed width).
  for (var row = 0; row < outH; row++) {
    final src = row * yPlane.bytesPerRow;
    final dst = row * outW;
    out.setRange(dst, dst + outW, yPlane.bytes, src);
  }

  // Chroma: one sample per 2x2 block; pixelStride is 2 when U and V are
  // interleaved in the same plane (the common CameraX layout) and 1 when the
  // planes are already planar.
  final uStride = uPlane.pixelStride;
  final vStride = vPlane.pixelStride;
  var uDst = ySize;
  var vDst = ySize + uvW * uvH;
  for (var row = 0; row < uvH; row++) {
    var uSrc = row * uPlane.bytesPerRow;
    var vSrc = row * vPlane.bytesPerRow;
    for (var col = 0; col < uvW; col++) {
      out[uDst++] = uPlane.bytes[uSrc];
      out[vDst++] = vPlane.bytes[vSrc];
      uSrc += uStride;
      vSrc += vStride;
    }
  }
  return out;
}

/// Convert a desktop `BGRA8888` camera frame (single plane, row stride via
/// `bytesPerRow`) into tightly packed RGBA for the MoQ video encoder.
Uint8List bgraToRgba(CameraImage image) {
  final outW = image.width & ~1;
  final outH = image.height & ~1;
  final plane = image.planes[0];
  final src = plane.bytes;
  final stride = plane.bytesPerRow;
  final out = Uint8List(outW * outH * 4);
  var dst = 0;
  for (var row = 0; row < outH; row++) {
    var srcRow = row * stride;
    for (var col = 0; col < outW; col++) {
      final b = src[srcRow];
      final g = src[srcRow + 1];
      final r = src[srcRow + 2];
      out[dst] = r;
      out[dst + 1] = g;
      out[dst + 2] = b;
      out[dst + 3] = 255;
      dst += 4;
      srcRow += 4;
    }
  }
  return out;
}

/// Accumulates arbitrary-size 16-bit PCM chunks from the microphone and hands
/// out exact 20 ms opus frames (960 mono samples = 1920 bytes at 48 kHz).
class AudioChunker {
  final List<int> _buffer = [];

  static const int frameBytes = 1920;

  void add(Uint8List chunk) => _buffer.addAll(chunk);

  /// Returns the next complete 1920-byte frame, or null if not enough data.
  Uint8List? take() {
    if (_buffer.length < frameBytes) return null;
    final frame = Uint8List.fromList(_buffer.sublist(0, frameBytes));
    _buffer.removeRange(0, frameBytes);
    return frame;
  }

  void clear() => _buffer.clear();
}
