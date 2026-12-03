import 'dart:async';
import 'dart:io' show Platform;
import 'dart:ui' as ui;

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';

import '../services.dart';

/// Full screen in-call view: remote video, local PiP preview, controls.
class CallScreen extends StatefulWidget {
  const CallScreen({super.key, required this.services});

  final AppServices services;

  @override
  State<CallScreen> createState() => _CallScreenState();
}

class _CallScreenState extends State<CallScreen> {
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  String get _duration {
    final started = widget.services.session.startedAt;
    if (started == null) return '';
    final elapsed = DateTime.now().difference(started);
    final m = elapsed.inMinutes;
    final s = elapsed.inSeconds % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.services.session;
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Stack(
          children: [
            // Remote video, full screen.
            Positioned.fill(
              child: ValueListenableBuilder<ui.Image?>(
                valueListenable: widget.services.engine.remoteVideo,
                builder: (context, image, _) {
                  if (image != null) {
                    return RawImage(
                      image: image,
                      fit: BoxFit.cover,
                      filterQuality: FilterQuality.medium,
                    );
                  }
                  return _WaitingForVideo(name: session.peerName ?? 'peer');
                },
              ),
            ),
            // Status / error banner.
            Positioned(
              top: 12,
              left: 16,
              right: 16,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    session.peerName ?? 'call',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    '${_duration}${session.error == null ? '' : '  -  ${session.error}'}',
                    style: TextStyle(color: Colors.tealAccent[200], fontSize: 13),
                  ),
                ],
              ),
            ),n            // Local preview (picture in picture).
            Positioned(
              top: 60,
              right: 16,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: SizedBox(
                  width: 120,
                  height: 170,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      const ColoredBox(color: Colors.black26),
                      Builder(builder: (context) {
                        final ctrl = widget.services.engine.localCamera;
                        if (ctrl == null) {
                          return const Icon(Icons.videocam_off, color: Colors.white38);
                        }
                        final preview = CameraPreview(ctrl);
                        // Desktop BGRA previews are not mirrored natively.
                        return Platform.isAndroid
                            ? preview
                            : Transform(
                                alignment: Alignment.center,
                                transform: Matrix4.diagonal3Values(-1, 1, 1),
                                child: preview,
                              );
                      }),
                    ],
                  ),
                ),
              ),
            ),
            // Controls.
            Positioned(
              bottom: 28,
              left: 0,
              right: 0,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  _RoundButton(
                    icon: session.micMuted ? Icons.mic_off : Icons.mic,
                    tooltip: session.micMuted ? 'unmute' : 'mute',
                    onPressed: session.toggleMic,
                  ),
                  _RoundButton(
                    icon: session.videoOff ? Icons.videocam_off : Icons.videocam,
                    tooltip: session.videoOff ? 'enable video' : 'disable video',
                    onPressed: session.toggleVideo,
                  ),
                  _RoundButton(
                    icon: Icons.call_end,
                    color: Colors.red.shade400,
                    tooltip: 'hang up',
                    onPressed: session.hangUp,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _WaitingForVideo extends StatelessWidget {
  const _WaitingForVideo({required this.name});

  final String name;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF1B2C2C), Color(0xFF101818)],
        ),
      ),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.videocam, size: 64, color: Colors.white24),
            const SizedBox(height: 16),
            Text(
              'connecting to $name...',
              style: const TextStyle(color: Colors.white54),
            ),
          ],
        ),
      ),
    );
  }
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({
    required this.icon,
    required this.onPressed,
    this.color,
    this.tooltip,
  });

  final IconData icon;
  final VoidCallback onPressed;
  final Color? color;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final button = Material(
      color: color ?? Colors.white24,
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onPressed,
        child: SizedBox(
          width: 64,
          height: 64,
          child: Icon(icon, color: Colors.white, size: 30),
        ),
      ),
    );
    if (tooltip == null) return button;
    return Tooltip(message: tooltip!, child: button);
  }
}
