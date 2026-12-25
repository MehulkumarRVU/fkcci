import 'dart:async';
import 'dart:io' show Platform;
import 'dart:ui' show Size;

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart' show ValueListenable, ValueNotifier;
import 'package:flutter/services.dart' show DeviceOrientation;
import 'package:google_mlkit_pose_detection/google_mlkit_pose_detection.dart' hide Pose;

import '../engine/landmark.dart';
import '../live/frame_units.dart';
import 'nv21.dart';
import 'pose_source.dart';

/// Live camera frames -> ML Kit pose (on-device) -> frame-unit poses. Frames that arrive
/// while the previous one is still being processed are dropped, so latency stays low.
class MlKitPoseSource extends PoseSource {
  final _out = StreamController<PoseFrame>.broadcast();
  final _detector = PoseDetector(options: PoseDetectorOptions(mode: PoseDetectionMode.stream));

  /// The camera in use; null while none is open (starting, switching, stopped).
  ValueListenable<CameraController?> get camera => _camera;
  final _camera = ValueNotifier<CameraController?>(null);
  List<CameraDescription> _cameras = [];
  int _cameraIndex = 0;
  bool _busy = false;
  Size? _lastSpace;

  /// False once stop() was called: a start or switch still in progress must not open a camera.
  bool _wanted = false;
  Future<void> _last = Future.value();

  /// Runs camera changes strictly one after another. Overlapping ones (leaving during start,
  /// two quick taps on switch) could leave a camera on that nothing closes any more.
  Future<void> _serial(Future<void> Function() change) {
    final next = _last.then((_) => change());
    _last = next.then((_) {}, onError: (Object _) {});
    return next;
  }

  final Stopwatch _clock = Stopwatch();

  MlKitPoseSource({bool preferFront = false}) : _preferFront = preferFront; // ignore: prefer_initializing_formals
  final bool _preferFront;

  @override
  Stream<PoseFrame> get frames => _out.stream;

  @override
  bool get isFrontCamera => _isFront(_camera.value);

  static bool _isFront(CameraController? c) => c?.description.lensDirection == CameraLensDirection.front;

  @override
  Future<void> start() {
    _wanted = true;
    return _serial(() async {
      _cameras = await availableCameras();
      if (_cameras.isEmpty) throw CameraException('no_camera', 'No camera found on this device.');
      final want = _preferFront ? CameraLensDirection.front : CameraLensDirection.back;
      final i = _cameras.indexWhere((c) => c.lensDirection == want);
      _cameraIndex = i >= 0 ? i : 0;
      await _open();
    });
  }

  Future<void> _open() async {
    if (!_wanted) return;
    final c = CameraController(
      _cameras[_cameraIndex],
      ResolutionPreset.medium,
      enableAudio: false,
      imageFormatGroup: Platform.isAndroid ? ImageFormatGroup.nv21 : ImageFormatGroup.bgra8888,
    );
    _camera.value = c;
    try {
      await c.initialize();
      _clock.start();
      await c.startImageStream(_onImage);
    } catch (_) {
      await _close();
      rethrow;
    }
  }

  @override
  Future<void> switchCamera() => _serial(() async {
    if (_cameras.length < 2 || !_wanted) return;
    final before = _cameraIndex;
    await _close();
    // Nobody is in view until the new camera has looked: clears the skeleton of the old one.
    if (_lastSpace case final space? when !_out.isClosed) _out.add(PoseFrame(null, space, _clock.elapsed));
    _cameraIndex = (before + 1) % _cameras.length;
    try {
      await _open();
    } catch (_) {
      _cameraIndex = before; // keep training with the camera that worked
      await _open();
      rethrow;
    }
  });

  Future<void> _close() async {
    final c = _camera.value;
    _camera.value = null;
    if (c == null) return;
    if (c.value.isStreamingImages) await c.stopImageStream();
    await c.dispose();
  }

  @override
  Future<void> stop() {
    _wanted = false;
    return _serial(() async {
      await _close();
      _clock.stop();
    });
  }

  static const _deviceRotation = {
    DeviceOrientation.portraitUp: 0,
    DeviceOrientation.landscapeLeft: 90,
    DeviceOrientation.portraitDown: 180,
    DeviceOrientation.landscapeRight: 270,
  };

  int _rotation(CameraController c) {
    final sensor = c.description.sensorOrientation;
    if (Platform.isIOS) return sensor;
    final device = _deviceRotation[c.value.deviceOrientation] ?? 0;
    return c.description.lensDirection == CameraLensDirection.front
        ? (sensor + device) % 360
        : (sensor - device + 360) % 360;
  }

  Future<void> _onImage(CameraImage image) async {
    final c = _camera.value;
    if (_busy || c == null) return;
    _busy = true;
    try {
      final rotation = _rotation(c);
      final android = Platform.isAndroid;
      final input = InputImage.fromBytes(
        bytes: android
            ? toNv21(image.width, image.height,
                [for (final p in image.planes) PlaneData(p.bytes, p.bytesPerRow, p.bytesPerPixel ?? 1)])
            : image.planes.first.bytes,
        metadata: InputImageMetadata(
          size: Size(image.width.toDouble(), image.height.toDouble()),
          rotation: InputImageRotationValue.fromRawValue(rotation) ?? InputImageRotation.rotation0deg,
          format: android
              ? InputImageFormat.nv21
              : InputImageFormatValue.fromRawValue(image.format.raw) ?? InputImageFormat.bgra8888,
          bytesPerRow: android ? image.width : image.planes.first.bytesPerRow,
        ),
      );
      final poses = await _detector.processImage(input);
      if (c != _camera.value) return; // switched or stopped meanwhile: this pose isn't on screen
      final space = uprightSpace(Size(image.width.toDouble(), image.height.toDouble()), rotation,
          iosStyle: Platform.isIOS);
      final longest = space.longestSide;
      final unitSpace = Size(space.width / longest, space.height / longest);
      _lastSpace = unitSpace;
      Pose? pose;
      if (poses.isNotEmpty) {
        final lms = poses.first.landmarks;
        pose = toFrameUnits([
          for (final type in PoseLandmarkType.values)
            if (lms[type] case final l?) RawPoint(l.x, l.y, l.z, l.likelihood) else const RawPoint(0, 0, 0, 0),
        ], space, mirror: _isFront(c));
      }
      if (!_out.isClosed) _out.add(PoseFrame(pose, unitSpace, _clock.elapsed));
    } catch (_) {
      // A dropped frame is better than a crashed session; the next frame retries.
    } finally {
      _busy = false;
    }
  }

  @override
  Future<void> dispose() async {
    await stop();
    await _detector.close();
    await _out.close();
  }
}

/// Landmark count check used by the UI: ML Kit's BlazePose layout matches the engine's.
const int expectedLandmarks = 33;
bool hasFullLayout(Pose p) => p.length == expectedLandmarks;
