import 'dart:async';
import 'dart:math' show Point;

// ignore: depend_on_referenced_packages
import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pocketcoach/pose/mlkit_pose_source.dart';
import 'package:pocketcoach/pose/pose_source.dart';
import 'package:pocketcoach/ui/training_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../ui/flow_test.dart' show services;

/// A phone with two cameras that records which ones are on.
class FakeCameras extends CameraPlatform {
  final open = <int>{};
  int created = 0;
  int mostOpen = 0;

  /// When set, listing the cameras waits for it (the permission dialog, a slow phone).
  Completer<void>? gate;

  /// The next camera to open fails.
  bool failNext = false;

  final _images = StreamController<CameraImageData>.broadcast();

  void send() => _images.add(CameraImageData(
        format: const CameraImageFormat(ImageFormatGroup.bgra8888, raw: 1111970369),
        planes: [CameraImagePlane(bytes: Uint8List(16), bytesPerRow: 8)],
        width: 2,
        height: 2,
      ));

  @override
  Future<List<CameraDescription>> availableCameras() async {
    await gate?.future;
    return const [
      CameraDescription(name: 'back', lensDirection: CameraLensDirection.back, sensorOrientation: 90),
      CameraDescription(name: 'front', lensDirection: CameraLensDirection.front, sensorOrientation: 270),
    ];
  }

  @override
  Future<int> createCameraWithSettings(CameraDescription description, MediaSettings mediaSettings) async {
    await Future<void>.delayed(const Duration(milliseconds: 10));
    if (failNext) {
      failNext = false;
      throw PlatformException(code: 'in_use', message: 'camera in use');
    }
    open.add(++created);
    if (open.length > mostOpen) mostOpen = open.length;
    return created;
  }

  @override
  Future<void> initializeCamera(int cameraId, {ImageFormatGroup imageFormatGroup = ImageFormatGroup.unknown}) async {}

  @override
  Stream<CameraInitializedEvent> onCameraInitialized(int cameraId) =>
      Stream.value(CameraInitializedEvent(cameraId, 720, 480, ExposureMode.auto, false, FocusMode.auto, false));

  @override
  Stream<CameraErrorEvent> onCameraError(int cameraId) => StreamController<CameraErrorEvent>().stream;

  @override
  Stream<DeviceOrientationChangedEvent> onDeviceOrientationChanged() =>
      StreamController<DeviceOrientationChangedEvent>().stream;

  @override
  bool supportsImageStreaming() => true;

  @override
  Stream<CameraImageData> onStreamedFrameAvailable(int cameraId, {CameraImageStreamOptions? options}) => _images.stream;

  @override
  Future<void> setExposurePoint(int cameraId, Point<double>? point) async {}

  @override
  Widget buildPreview(int cameraId) => Text('preview $cameraId');

  @override
  Future<void> dispose(int cameraId) async {
    await Future<void>.delayed(const Duration(milliseconds: 10));
    open.remove(cameraId);
  }
}

void main() {
  late FakeCameras cameras;

  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    CameraPlatform.instance = cameras = FakeCameras();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('google_mlkit_pose_detector'), (_) async => null);
  });

  test('leaving while the camera is still starting leaves no camera on', () async {
    cameras.gate = Completer();
    final source = MlKitPoseSource();
    final starting = source.start();
    final leaving = source.dispose();
    cameras.gate!.complete();
    await Future.wait([starting, leaving]);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(cameras.open, isEmpty);
  });

  test('two quick taps on switch never open two cameras at once', () async {
    final source = MlKitPoseSource();
    await source.start();
    await Future.wait([source.switchCamera(), source.switchCamera()]);
    expect(cameras.mostOpen, 1);
    expect(cameras.open, hasLength(1));
    expect(source.isFrontCamera, isFalse, reason: 'switched twice: back to the first camera');
    await source.dispose();
    expect(cameras.open, isEmpty);
  });

  test('when the other camera cannot open, the first one comes back', () async {
    final source = MlKitPoseSource();
    await source.start();
    cameras.failNext = true;
    await expectLater(source.switchCamera(), throwsA(isA<CameraException>()));
    expect(cameras.open, hasLength(1));
    expect(source.isFrontCamera, isFalse);
    await source.dispose();
  });

  test('a pose from the camera before a switch is not shown over the new one', () async {
    final answer = Completer<Object?>();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('google_mlkit_pose_detector'),
        (call) async => call.method == 'vision#startPoseDetector' ? answer.future : null);
    final source = MlKitPoseSource();
    final frames = <Object>[];
    final sub = source.frames.listen(frames.add);
    await source.start();
    cameras.send();
    await Future<void>.delayed(Duration.zero);
    await source.switchCamera();
    answer.complete(<Object?>[]);
    await Future<void>.delayed(const Duration(milliseconds: 5));
    expect(frames, isEmpty);
    cameras.send(); // the new camera's own frames do arrive
    await Future<void>.delayed(const Duration(milliseconds: 5));
    expect(frames, hasLength(1));
    await sub.cancel();
    await source.dispose();
  });

  test('switching cameras clears the pose drawn from the old one', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('google_mlkit_pose_detector'), (call) async {
      if (call.method != 'vision#startPoseDetector') return null;
      return [
        [
          for (var i = 0; i < 33; i++) {'type': i, 'x': 1.0, 'y': 1.0, 'z': 0.0, 'likelihood': 0.9},
        ],
      ];
    });
    final source = MlKitPoseSource();
    final frames = <PoseFrame>[];
    final sub = source.frames.listen(frames.add);
    await source.start();
    cameras.send();
    await Future<void>.delayed(const Duration(milliseconds: 5));
    expect(frames.single.pose, isNotNull);
    await source.switchCamera();
    await Future<void>.delayed(const Duration(milliseconds: 5));
    expect(frames.last.pose, isNull);
    await sub.cancel();
    await source.dispose();
  });

  testWidgets('the preview follows a camera switch', (t) async {
    // Cancelling the image stream completes on the real event loop, the fake camera's delays
    // on the test clock: advance both.
    Future<void> settle() async {
      for (var i = 0; i < 10; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 1)));
        await t.pump(const Duration(milliseconds: 20));
      }
    }

    final s = await services(source: MlKitPoseSource.new);
    await t.pumpWidget(MaterialApp(
      home: TrainingScreen(services: s, sport: 'gym', skill: 'Squat Form', level: 'beginner', hand: 'right'),
    ));
    await t.pump(const Duration(milliseconds: 50));
    await t.pump();
    expect(find.text('preview 1'), findsOneWidget);
    await t.tap(find.byTooltip('Switch camera'));
    await t.pump(const Duration(milliseconds: 5)); // the old camera is closing
    expect(t.takeException(), isNull);
    await settle();
    expect(find.text('preview 2'), findsOneWidget);

    cameras.failNext = true;
    await t.tap(find.byTooltip('Switch camera'));
    await settle();
    expect(t.takeException(), isNull);
    expect(find.text('preview 3'), findsOneWidget);
    expect(find.text("The camera couldn't be switched. Try again."), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await settle();
    expect(cameras.open, isEmpty);
  });
}
