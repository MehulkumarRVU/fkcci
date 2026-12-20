import 'dart:async';
import 'dart:io' show Platform;
import 'dart:ui' show Size;

import 'package:camera/camera.dart';
import 'package:flutter/services.dart' show DeviceOrientation;
import 'package:google_mlkit_pose_detection/google_mlkit_pose_detection.dart' hide Pose;

import '../engine/landmark.dart';
import '../live/frame_units.dart';
import 'pose_source.dart';

/// Live camera frames -> ML Kit pose (on-device) -> frame-unit poses. Frames that arrive
/// while the previous one is still being processed are dropped, so latency stays low.
class MlKitPoseSource extends PoseSource {
  final _out = StreamController<PoseFrame>.broadcast();
  final _detector = PoseDetector(options: PoseDetectorOptions(mode: PoseDetectionMode.stream));
  CameraController? controller;
  List<CameraDescription> _cameras = [];
  int _cameraIndex = 0;
  bool _busy = false;
  final Stopwatch _clock = Stopwatch();

  MlKitPoseSource({bool preferFront = false}) : _preferFront = preferFront; // ignore: prefer_initializing_formals
  final bool _preferFront;

  @override
  Stream<PoseFrame> get frames => _out.stream;

  @override
  bool get isFrontCamera => controller?.description.lensDirection == CameraLensDirection.front;

  @override
  Future<void> start() async {
    _cameras = await availableCameras();
    if (_cameras.isEmpty) throw CameraException('no_camera', 'No camera found on this device.');
    final want = _preferFront ? CameraLensDirection.front : CameraLensDirection.back;
    final i = _cameras.indexWhere((c) => c.lensDirection == want);
    _cameraIndex = i >= 0 ? i : 0;
    await _open();
  }

  Future<void> _open() async {
    final c = CameraController(
      _cameras[_cameraIndex],
      ResolutionPreset.medium,
      enableAudio: false,
      imageFormatGroup: Platform.isAndroid ? ImageFormatGroup.nv21 : ImageFormatGroup.bgra8888,
    );
    controller = c;
    await c.initialize();
    _clock.start();
    await c.startImageStream(_onImage);
  }

  @override
  Future<void> switchCamera() async {
    if (_cameras.length < 2) return;
    await _close();
    _cameraIndex = (_cameraIndex + 1) % _cameras.length;
    await _open();
  }

  Future<void> _close() async {
    final c = controller;
    controller = null;
    if (c == null) return;
    if (c.value.isStreamingImages) await c.stopImageStream();
    await c.dispose();
  }

  @override
  Future<void> stop() async {
    await _close();
    _clock.stop();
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
    final c = controller;
    if (_busy || c == null) return;
    _busy = true;
    try {
      final rotation = _rotation(c);
      final input = InputImage.fromBytes(
        bytes: image.planes.first.bytes,
        metadata: InputImageMetadata(
          size: Size(image.width.toDouble(), image.height.toDouble()),
          rotation: InputImageRotationValue.fromRawValue(rotation) ?? InputImageRotation.rotation0deg,
          format: InputImageFormatValue.fromRawValue(image.format.raw) ??
              (Platform.isAndroid ? InputImageFormat.nv21 : InputImageFormat.bgra8888),
          bytesPerRow: image.planes.first.bytesPerRow,
        ),
      );
      final poses = await _detector.processImage(input);
      final space = uprightSpace(Size(image.width.toDouble(), image.height.toDouble()), rotation,
          iosStyle: Platform.isIOS);
      final longest = space.longestSide;
      final unitSpace = Size(space.width / longest, space.height / longest);
      Pose? pose;
      if (poses.isNotEmpty) {
        final lms = poses.first.landmarks;
        pose = toFrameUnits([
          for (final type in PoseLandmarkType.values)
            if (lms[type] case final l?) RawPoint(l.x, l.y, l.z, l.likelihood) else const RawPoint(0, 0, 0, 0),
        ], space, mirror: isFrontCamera);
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
