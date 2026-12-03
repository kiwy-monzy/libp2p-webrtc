# MoQ Call

**Video + audio calling for Flutter (Android APK + Windows EXE) built on [Media over QUIC](https://github.com/moq-dev/moq) (moq-dev/moq).**

An Android phone can call your Windows PC over Wi-Fi/LAN and both sides see and hear
each other. Everything runs through the official MoQ Dart bindings (`moq` + `moq_ffi`,
UniFFI + Dart Native Assets), which ship prebuilt native libraries for
`aarch64-linux-android`, `armv7-linux-androideabi`, `x86_64-linux-android` and
`x86_64-pc-windows-msvc` from the [moq-ffi release](https://github.com/moq-dev/moq/releases/tag/moq-ffi-v0.4.3)
and carry Opus/H.264 encoders + decoders inside the native library (MediaCodec on
Android, Media Foundation on Windows, openh264 software fallback).

## How a call works

```
Android phone                       Windows PC (host)
+----------------+                  +------------------------------+
| MoQ Call app   |   QUIC/WebTr.    | MoQ Call app                 |
|  camera -> H264| <==============> |  [built-in MoQ relay]        |
|  mic -> Opus   |   moq_ffi.so/.dll|  [broadcast: call/<room>/pc] |
|  subscribe PC  |                  |  camera -> H264, mic -> Opus |
+----------------+                  +------------------------------+
        ^                signaling: raw JSON frames on the 'signal' track
        |                invite -> accept -> media -> hangup
        +--- discovers the PC via MoQ announcements under 'call/<room>/...'
```

1. **Room join**: both devices connect to the same relay (the PC hosts one in-process
   over LAN, or any public relay for internet calls) and announce a broadcast at
   `call/<room>/<deviceId>` containing a catalog with an `mic` (Opus) and a
   `camera` (H.264) rendition plus a raw `signal` track.
2. **Presence**: each client streams MoQ `announcements()` under its room prefix to
   list which devices are online.
3. **Call**: the caller sends `{t: invite}` frames on the callee's `signal` track.
   The callee accepts, rejects, or reports busy; `accept` makes both sides start
   publishing their camera/mic and subscribing to the peer's catalog renditions.
4. **Media**: the native MoQ stack encodes and decodes inside `moq_ffi`. Video frames
   arrive as RGBA pixels rendered with `RawImage`; audio arrives as 48 kHz f32 PCM
   pushed into a real-time SoLoud stream. Mic capture (16-bit PCM via `record`) is
   chunked into 20 ms Opus frames; camera capture streams YUV420 (Android) or BGRA
   (Windows via `camera_desktop`) into the native encoder.
5. **Hangup** stops publishers, cancels subscriptions and tears the session down.

## Repository layout

```
moq_call/
  pubspec.yaml            app + vendored package wiring
  packages/moq_api/       vendored `moq` Dart wrapper (MIT, from moq-dev/moq)
                          pinned to moq_ffi 0.4.3, the published release with
                          prebuilt Android/Windows native libraries
  lib/                    app code
    engine/               MoQ session, call state machine, media pipelines
    ui/                   home + call screens
  scripts/                CI helpers (Android manifest/gradle patching)
  packaging/              Inno Setup script for the Windows EXE installer
.github/workflows/moq-call.yml   builds APK + Windows EXE/MSI-style installers
```

## Building

Requirements: Flutter stable with Dart >= 3.11 (Dart Native Assets are used to fetch
the moq native library at build time; no Rust toolchain is needed).

```sh
# Android APK
cd moq_call
flutter create . --platforms android --project-name moq_call --org dev.moqcall
bash scripts/prepare_android.sh   # minSdk 26 + camera/mic permissions
flutter pub get
flutter build apk --release
# -> build/app/outputs/flutter-apk/app-release.apk

# Windows (EXE + Inno Setup installer)
flutter create . --platforms windows --project-name moq_call --org dev.moqcall
flutter pub get
flutter build windows --release
# -> build/windows/x64/runner/Release/moq_call.exe (+ MoQCall-Setup.exe via ISCC)
```

Or just let CI do it: `.github/workflows/moq-call.yml` builds both targets on every
push to this branch and attaches `MoQCall-android.apk`, `MoQCall-Setup.exe` and a
portable `MoQCall-windows.zip` as artifacts.

## Using the app

1. **PC**: start MoQ Call, switch **Host relay** on (binds `0.0.0.0:4443`), note the
   LAN IP, join a room code, e.g. `home`.
2. **Phone**: connect to `https://<pc-ip>:4443` (TLS verification is disabled since
   the relay uses a generated self-signed certificate), join the same room.
3. The PC appears in the device list - tap **Call**. On the PC, accept. Both sides
   now see and hear each other.
4. For internet calls, point both apps at any MoQ relay (e.g. the
   [moq-dev relay](https://github.com/moq-dev/moq)) instead.

## Notes and limitations

- The Dart MoQ API is experimental upstream; this app vendors it (MIT) at the
  revision matching `moq_ffi` 0.4.3 to keep the ABI stable.
- `tlsVerify: false` is used for LAN calls against the generated self-signed cert.
  Pin `certFingerprints()` for production use.
- Signaling frames are sent per group on the `signal` track; a subscribe-side race
  is possible if an invite is sent the instant a peer appears - the UI allows
  re-dialing.
- Desktop camera frames are BGRA and mirrored previews are handled in-app.
