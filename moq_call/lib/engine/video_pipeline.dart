import 'dart:async';
import 'dart:io' show Platform;

import 'package:camera/camera.dart';
import 'package:moq_api/moq_api.dart';

import 'convert.dart';

int _nowUs() => DateTime.now().microsecondsSinceEpoch;

/// Captures the local camera and publishes frames on a MoQ video track.
///
/// Android streams YUV420 which is converted to packed I420; Windows (via
/// `camera_desktop`) streams BGRA which is converted to packed RGBA. The
/// native encoder is opened lazily on the first frame, once the capture
/// resolution is known.
class VideoPublisher {
  VideoPublisher({required this.openProducer});

  /// Opens a native encoder + track for the given input layout.
  final MoqVideoProducer Function(int width, int height, MoqVideoPixelFormat format)
  openProducer;

  CameraController? controller;
  List<CameraDescription> cameras = const [];
  int cameraIndex = 0;
  MoqVideoProducer? producer;
  int? width;
  int? height;
  bool enabled = true;
  int dropped = 0;

  /// Called once the camera controller is ready so the UI can show a preview.
  void Function(CameraController controller)? onController;

  Future<void> start({void Function(CameraController controller)? onController}) async {
    this.onController = onController;
    cameras = await availableCameras();
    if (cameras.isEmpty) {
      throw StateError('no camera available on this device');
    }
    cameraIndex = cameras.indexWhere(
      (c) => c.lensDirection == CameraLensDirection.back,
    );
    if (cameraIndex < 0) cameraIndex = 0;
    await _openCamera();
  }

  Future<void> _openCamera() async {
    final group = Platform.isAndroid ? ImageFormatGroup.yuv420 : ImageFormatGroup.bgra8888;
    final ctrl = CameraController(
      cameras[cameraIndex],
      ResolutionPreset.medium,
      enableAudio: false,
      imageFormatGroup: group,
    );
    controller = ctrl;
    await ctrl.initialize();
    onController?.call(ctrl);
    await ctrl.startImageStream(_onFrame);
  }

  Future<void> _onFrame(CameraImage image) async {
    if (!enabled) return;

    final frameW = image.width & ~1;
    final frameH = image.height & ~1;

    producer ??= openProducer(frameW, frameH, _inputFormat());
    width = frameW;
    height = frameH;

    if (image.width != frameW || image.height != frameH || image.width != width) {
      // Mid-call resolution changes are not supported; skip this frame.
      return;
    }

    final Uint8ListFunction convert =
        Platform.isAndroid ? yuv420ToI420 : bgraToRgba;
    final data = convert(image);
    try {
      producer!.write(frame: MoqVideoFrame(timestampUs: _nowUs(), data: data));
    } on MoqException {
      // Encoder closed (stop) - ignore.
    } catch (_) {
      dropped++;
    }
  }

  MoqVideoPixelFormat _inputFormat() =>
      Platform.isAndroid ? MoqVideoPixelFormat.i420 : MoqVideoPixelFormat.rgba;

  Future<void> stop() async {
    enabled = false;
    try {
      await controller?.stopImageStream();
    } catch (_) {}
    try {
      await controller?.dispose();
    } catch (_) {}
    controller = null;
    try {
      producer?.finish();
    } catch (_) {}
    producer = null;
  }
}

typedef Uint8ListFunction = Uint8List Function(CameraImage image);
