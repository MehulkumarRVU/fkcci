import 'dart:typed_data';

/// One camera plane as the camera plugin reports it.
class PlaneData {
  final Uint8List bytes;
  final int rowStride;
  final int pixelStride;
  const PlaneData(this.bytes, this.rowStride, this.pixelStride);
}

/// Builds the full NV21 buffer ML Kit expects on Android (Y, then interleaved V/U).
///
/// The camera may give a single NV21 plane, three NV21 planes whose first one already
/// holds the whole frame, or three YUV_420_888 planes with row and pixel strides.
/// Passing only the first plane of the last kind made ML Kit fail on every frame.
Uint8List toNv21(int width, int height, List<PlaneData> planes) {
  final ySize = width * height;
  final total = ySize + 2 * (width ~/ 2) * (height ~/ 2);
  final first = planes.first.bytes;
  if (planes.length == 1 || (first.length >= total && planes.first.rowStride == width)) {
    return first.length == total ? first : Uint8List.sublistView(first, 0, total);
  }
  final out = Uint8List(total);
  final y = planes[0];
  for (var r = 0; r < height; r++) {
    final from = r * y.rowStride;
    final end = (from + width).clamp(0, y.bytes.length); // last row may be unpadded
    if (end > from) out.setRange(r * width, r * width + end - from, y.bytes, from);
  }
  final u = planes[1], v = planes[2];
  var o = ySize;
  for (var r = 0; r < height ~/ 2; r++) {
    for (var c = 0; c < width ~/ 2; c++) {
      final vi = r * v.rowStride + c * v.pixelStride;
      final ui = r * u.rowStride + c * u.pixelStride;
      out[o++] = vi < v.bytes.length ? v.bytes[vi] : 0;
      out[o++] = ui < u.bytes.length ? u.bytes[ui] : 0;
    }
  }
  return out;
}
