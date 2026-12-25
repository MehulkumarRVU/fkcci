import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pocketcoach/pose/nv21.dart';

void main() {
  const w = 4, h = 2;

  test('a single NV21 plane passes through unchanged', () {
    final nv21 = Uint8List.fromList(List.generate(12, (i) => i));
    expect(toNv21(w, h, [PlaneData(nv21, w, 1)]), nv21);
  });

  test('three planes whose first already holds the frame use the first', () {
    final full = Uint8List.fromList(List.generate(12, (i) => i));
    final out = toNv21(w, h, [PlaneData(full, w, 1), PlaneData(Uint8List(3), w, 2), PlaneData(Uint8List(3), w, 2)]);
    expect(out, full);
  });

  test('YUV_420_888 planes with padding and pixel stride become NV21', () {
    // Y rows padded to stride 6; chroma interleaved (pixel stride 2), row stride 6.
    final y = Uint8List.fromList([1, 2, 3, 4, 0, 0, 5, 6, 7, 8]); // last row shorter, as on real devices
    final u = Uint8List.fromList([10, 0, 11]);
    final v = Uint8List.fromList([20, 0, 21]);
    final out = toNv21(w, h, [PlaneData(y, 6, 1), PlaneData(u, 6, 2), PlaneData(v, 6, 2)]);
    expect(out, [1, 2, 3, 4, 5, 6, 7, 8, 20, 10, 21, 11]);
  });

  test('planar chroma (pixel stride 1) is interleaved V then U', () {
    final y = Uint8List.fromList(List.generate(8, (i) => i + 1));
    final out = toNv21(w, h, [PlaneData(y, 4, 1), PlaneData(Uint8List.fromList([10, 11]), 2, 1), PlaneData(Uint8List.fromList([20, 21]), 2, 1)]);
    expect(out, [1, 2, 3, 4, 5, 6, 7, 8, 20, 10, 21, 11]);
  });
}
