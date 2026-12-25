import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/services.dart' show rootBundle;
import 'package:material_ui/material_ui.dart';

import 'theme.dart';
import 'widgets.dart';

typedef _Vec = ({double x, double y, double z});

_Vec _sub(_Vec a, _Vec b) => (x: a.x - b.x, y: a.y - b.y, z: a.z - b.z);
_Vec _lerp(_Vec a, _Vec b, double t) => (x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t, z: a.z + (b.z - a.z) * t);
_Vec _cross(_Vec a, _Vec b) => (x: a.y * b.z - a.z * b.y, y: a.z * b.x - a.x * b.z, z: a.x * b.y - a.y * b.x);
_Vec _norm(_Vec a) {
  final l = math.sqrt(a.x * a.x + a.y * a.y + a.z * a.z);
  return l < 1e-6 ? (x: 0, y: 1, z: 0) : (x: a.x / l, y: a.y / l, z: a.z / l);
}

/// The website's athlete (frontend/js/athlete3d.js) in the pose of [sport]. He forms out of a cloud of
/// points and falls back into points for a turn whenever the sport changes. Once he stands, a picture
/// rendered from the 3D model (ml_lab/scripts/render_app_athlete.js) takes over, so he is solid and
/// costs nothing while the user reads.
class ParticleAthlete extends StatefulWidget {
  final String sport;

  /// Left-handed athletes see themselves mirrored.
  final bool mirrored;
  const ParticleAthlete({super.key, required this.sport, this.mirrored = false});

  @override
  State<ParticleAthlete> createState() => _ParticleAthleteState();
}

class _ParticleAthleteState extends State<ParticleAthlete> with TickerProviderStateMixin {
  static Map<String, List<_Vec>>? _poses;

  late final _birth = AnimationController(vsync: this, duration: const Duration(milliseconds: 2400));
  late final _change = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100), value: 1);

  /// 0: only points, 1: only the picture.
  late final _solid = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 650),
    reverseDuration: const Duration(milliseconds: 220),
  );
  List<_Vec>? _from, _to;
  ui.Image? _picture, _next;

  @override
  void initState() {
    super.initState();
    for (final part in [_birth, _change, _solid]) {
      part.addStatusListener((_) => _solidify());
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_to != null) return;
    // Already loaded when onboarding opens a second time ("Delete all my data").
    _poses == null ? _load() : _appear();
  }

  void _appear() {
    _from = _to = _pose(widget.sport);
    reduceMotion(context) ? _birth.value = 1 : _birth.forward();
    _loadPicture();
  }

  Future<void> _loadPicture() async {
    final sport = _poses!.containsKey(widget.sport) ? widget.sport : 'guard';
    final ui.Image picture;
    try {
      final bytes = await rootBundle.load('assets/athlete/$sport.webp');
      final codec = await ui.instantiateImageCodec(bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes));
      picture = (await codec.getNextFrame()).image;
      codec.dispose();
    } catch (_) {
      return; // The points stay.
    }
    if (!mounted || _pose(widget.sport) != _poses![sport]) return picture.dispose(); // changed again meanwhile
    _next?.dispose();
    _next = picture;
    _solidify();
  }

  /// The picture appears when it is loaded and the points have arrived.
  void _solidify() {
    if (!mounted || _next == null || !_birth.isCompleted || !_change.isCompleted || !_solid.isDismissed) return;
    setState(() {
      _picture?.dispose();
      _picture = _next;
      _next = null;
    });
    reduceMotion(context) ? _solid.value = 1 : _solid.forward();
  }

  Future<void> _load() async {
    try {
      _poses ??= (jsonDecode(await rootBundle.loadString('assets/demo/athlete_poses.json')) as Map<String, dynamic>)
          .map((name, raw) => MapEntry(name, _complete(raw as List)));
    } catch (_) {
      return; // Decoration only: without it the screen is still complete.
    }
    if (mounted) setState(_appear);
  }

  List<_Vec> _pose(String sport) => _poses![sport] ?? _poses!['guard']!;

  @override
  void didUpdateWidget(ParticleAthlete old) {
    super.didUpdateWidget(old);
    if (old.sport == widget.sport || _to == null) return;
    _from = blendPose(_from!, _to!, Curves.easeOutCubic.transform(_change.value));
    _to = _pose(widget.sport);
    _next?.dispose();
    _next = null;
    if (reduceMotion(context)) {
      _solid.value = 0;
      _change.value = 1;
    } else {
      _solid.reverse();
      _change.forward(from: 0);
    }
    _loadPicture();
  }

  @override
  void dispose() {
    _birth.dispose();
    _change.dispose();
    _solid.dispose();
    _picture?.dispose();
    _next?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: RepaintBoundary(
      child: CustomPaint(
        size: Size.infinite,
        painter: _to == null ? null : _AthletePainter(_from!, _to!, _birth, _change, _solid, _picture, widget.mirrored),
      ),
    ),
  );
}

// Joints: nose, ears, shoulders, elbows, wrists, fingers, hips, knees, ankles, toes (left, right),
// then pelvis 19, neck 20 and head 21, which are worked out here.
List<_Vec> _complete(List<dynamic> raw) {
  final p = <_Vec>[
    for (final v in raw) (x: (v[0] as num).toDouble(), y: (v[1] as num).toDouble(), z: (v[2] as num).toDouble()),
  ];
  p
    ..add(_lerp(p[11], p[12], .5))
    ..add(_lerp(p[3], p[4], .5));
  final ears = _lerp(p[1], p[2], .5);
  return p..add(ears);
}

const _tree = [
  (19, 11), (19, 12), (19, 20), (20, 3), (20, 4), (20, 0), (20, 1), (20, 2), (20, 21), (3, 5), (5, 7), (7, 9),
  (4, 6), (6, 8), (8, 10), (11, 13), (13, 15), (15, 17), (12, 14), (14, 16), (16, 18), //
];

/// Blends two poses bone by bone, so limbs keep their length on the way.
@visibleForTesting
List<({double x, double y, double z})> blendPose(
  List<({double x, double y, double z})> a,
  List<({double x, double y, double z})> b,
  double t,
) {
  if (t >= 1 || identical(a, b)) return b;
  final out = List<_Vec>.filled(a.length, a[19]);
  out[19] = _lerp(a[19], b[19], t);
  for (final (parent, child) in _tree) {
    final da = _sub(a[child], a[parent]), db = _sub(b[child], b[parent]);
    double length(_Vec v) => math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z);
    final l = length(da) + (length(db) - length(da)) * t;
    final dir = _norm(_lerp(_norm(da), _norm(db), t));
    out[child] = (x: out[parent].x + dir.x * l, y: out[parent].y + dir.y * l, z: out[parent].z + dir.z * l);
  }
  return out;
}

// (from, to, radius at from, radius at to, bulge, points)
const _limbs = [
  (3, 5, .056, .04, .25, 342), (5, 7, .043, .027, .3, 288), (7, 9, .042, .036, .35, 144),
  (4, 6, .056, .04, .25, 342), (6, 8, .043, .027, .3, 288), (8, 10, .042, .036, .35, 144),
  (11, 13, .088, .054, .18, 594), (13, 15, .056, .032, .42, 450), (15, 17, .04, .03, .2, 144),
  (12, 14, .088, .054, .18, 594), (14, 16, .056, .032, .42, 450), (16, 18, .04, .03, .2, 144),
  (20, 21, .055, .05, .0, 90), (20, 3, .05, .066, .0, 144), (20, 4, .05, .066, .0, 144),
  (19, 11, .09, .088, .0, 90), (19, 12, .09, .088, .0, 90), //
];
const _torsoPoints = 1330, _headPoints = 430;

class _AthletePainter extends CustomPainter {
  final List<_Vec> from, to;
  final Animation<double> birth, change, solid;
  final ui.Image? picture;
  final bool mirrored;
  _AthletePainter(this.from, this.to, this.birth, this.change, this.solid, this.picture, this.mirrored)
    : super(repaint: Listenable.merge([birth, change, solid]));

  /// Metres shown from top to bottom of a picture: 5.4 m away, 30 degrees of view.
  static final _pictureSpan = 2 * 5.4 * math.tan(math.pi / 12);

  static final _total = _torsoPoints + _headPoints + _limbs.fold<int>(0, (sum, l) => sum + l.$6);

  /// Four fixed random numbers per point: position along, angle, and two for the cloud.
  static final _seed = () {
    final random = math.Random(7);
    return Float64List.fromList([for (var i = 0; i < _total * 4; i++) random.nextDouble()]);
  }();

  // Dots are sorted into shades, and each shade is drawn in one call.
  static const _shades = 12;
  static final _colors = [
    for (var i = 0; i < _shades; i++)
      Color.lerp(
        i < 6 ? PC.teal : PC.mist,
        i < 6 ? PC.mist : PC.ice,
        i < 6 ? i / 6 : (i - 6) / 5,
      )!,
  ];
  static final _buffers = [for (var i = 0; i < _shades; i++) Float32List(_total * 2)];

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final shown = picture == null ? 0.0 : solid.value;
    // The points give way in the second half, when the picture already covers them.
    final dots = (2 - 2 * shown).clamp(0.0, 1.0);
    if (dots > 0) _paintPoints(canvas, size, dots);
    if (shown == 0) return;
    final side = _pictureSpan * math.min(size.height / 2.25, size.width / 1.75);
    canvas
      ..save()
      ..translate(size.width / 2, size.height / 2)
      ..scale(mirrored ? -1 : 1, 1)
      ..drawImageRect(
        picture!,
        Offset.zero & Size(picture!.width.toDouble(), picture!.height.toDouble()),
        Rect.fromCenter(center: Offset.zero, width: side, height: side),
        Paint()
          ..filterQuality = FilterQuality.medium
          ..color = Color.fromRGBO(0, 0, 0, shown),
      )
      ..restore();
  }

  void _paintPoints(Canvas canvas, Size size, double opacity) {
    final eased = Curves.easeOutCubic.transform(change.value);
    final joints = blendPose(from, to, eased);
    final born = birth.value;
    final counts = List<int>.filled(_shades, 0);

    // One full turn while the pose changes, and a slow half turn while forming.
    final yaw = -.45 + (1 - eased) * math.pi * 2 + (1 - Curves.easeOut.transform(born)) * 1.8;
    final sin = math.sin(yaw), cos = math.cos(yaw), side = mirrored ? -1.0 : 1.0;
    final top = joints.map((j) => j.y).reduce(math.max);
    final centre = math.max(.42, top * .52);
    const distance = 5.4;
    // The tallest pose (arms up) still fits; so does the widest in a narrow space.
    final scale = math.min(size.height / 2.25, size.width / 1.75) * distance;

    void dot(int seed, double x, double y, double z, double nx, double ny, double nz) {
      final s0 = _seed[seed * 4 + 2], s1 = _seed[seed * 4 + 3];
      final start = (y / 1.9).clamp(0.0, 1.0) * .45 + s0 * .2;
      var here = ((born - start) / .35).clamp(0.0, 1.0);
      here = here * here * (3 - 2 * here);
      if (here < 1) {
        final turn = s1 * 6.283 + (1 - here) * 2.4, reach = 1 + s0 * 1.6;
        x += (math.cos(turn) * reach - x) * (1 - here);
        y += (s1 * 2.2 - y) * (1 - here);
        z += (math.sin(turn) * reach - z) * (1 - here);
      }
      final vx = x * cos - z * sin, vz = x * sin + z * cos;
      final facing = nx * sin + nz * cos;
      if (here == 1 && facing < -.05) return; // the far side of the body
      final light = math.max(0, -.72 * (nx * cos - nz * sin) * side + .53 * ny + .43 * facing);
      final rim = math.pow(1 - facing.clamp(0, 1), 2.2);
      final shade = ((.18 + .5 * light + .4 * rim) * here + .3 * (1 - here)).clamp(0.0, .999);
      final depth = distance - vz;
      final bucket = (shade * _shades).floor(), n = counts[bucket]++;
      _buffers[bucket][n * 2] = size.width / 2 + side * vx * scale / depth;
      _buffers[bucket][n * 2 + 1] = size.height / 2 - (y - centre) * scale / depth;
    }

    var i = 0;
    for (final (a, b, ra, rb, bulge, count) in _limbs) {
      final p = joints[a], q = joints[b];
      final axis = _norm(_sub(q, p));
      final u = _norm(_cross(axis, axis.z.abs() > .8 ? (x: 0, y: 1, z: 0) : (x: 0, y: 0, z: 1)));
      final v = _cross(axis, u);
      for (final end = i + count; i < end; i++) {
        final t = _seed[i * 4], angle = _seed[i * 4 + 1] * math.pi * 2;
        final r = (ra + (rb - ra) * t) * (1 + bulge * math.sin(math.pi * math.pow(t, .75)));
        final c = math.cos(angle), s = math.sin(angle);
        final nx = c * u.x + s * v.x, ny = c * u.y + s * v.y, nz = c * u.z + s * v.z;
        dot(i, p.x + (q.x - p.x) * t + nx * r, p.y + (q.y - p.y) * t + ny * r, p.z + (q.z - p.z) * t + nz * r, nx, ny, nz);
      }
    }

    final hips = joints[19], neck = joints[20], up = _norm(_sub(neck, hips));
    final acrossHips = _sub(joints[11], joints[12]), acrossTop = _sub(joints[3], joints[4]);
    for (final end = i + _torsoPoints; i < end; i++) {
      final t = _seed[i * 4], angle = _seed[i * 4 + 1] * math.pi * 2;
      final right = _norm(_lerp(acrossHips, acrossTop, t)), front = _norm(_cross(right, up));
      final waist = 1 - .16 * math.exp(-math.pow((t - .36) / .2, 2));
      final cap = math.sqrt(math.max(0, 1 - math.pow(math.max(0, (t - .86) / .22), 2)));
      final w = (.155 + .03 * t) * waist * cap, d = (.1 + .018 * t) * waist * cap;
      final c = math.cos(angle), s = math.sin(angle), h = -.06 + .11 * t;
      final n = _norm((x: c * right.x * d + s * front.x * w, y: c * right.y * d + s * front.y * w, z: c * right.z * d + s * front.z * w));
      dot(
        i,
        hips.x + (neck.x - hips.x) * t + up.x * h + c * right.x * w + s * front.x * d,
        hips.y + (neck.y - hips.y) * t + up.y * h + c * right.y * w + s * front.y * d,
        hips.z + (neck.z - hips.z) * t + up.z * h + c * right.z * w + s * front.z * d,
        n.x, n.y, n.z,
      );
    }

    final head = joints[21], right = _norm(_sub(joints[1], joints[2]));
    var face = _sub(joints[0], head);
    final along = face.x * right.x + face.y * right.y + face.z * right.z;
    face = _norm((x: face.x - right.x * along, y: face.y - right.y * along, z: face.z - right.z * along));
    final crown = _cross(face, right);
    for (final end = i + _headPoints; i < end; i++) {
      final y = 1 - 2 * _seed[i * 4], angle = _seed[i * 4 + 1] * math.pi * 2, ring = math.sqrt(1 - y * y);
      final c = math.cos(angle) * ring, s = math.sin(angle) * ring;
      dot(
        i,
        head.x + right.x * c * .078 + crown.x * y * .118 + face.x * s * .096,
        head.y + right.y * c * .078 + crown.y * y * .118 + face.y * s * .096,
        head.z + right.z * c * .078 + crown.z * y * .118 + face.z * s * .096,
        right.x * c + crown.x * y + face.x * s,
        right.y * c + crown.y * y + face.y * s,
        right.z * c + crown.z * y + face.z * s,
      );
    }

    final paint = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeWidth = (size.height * .0062).clamp(1.2, 3.0);
    for (var shade = 0; shade < _shades; shade++) {
      if (counts[shade] == 0) continue;
      paint.color = _colors[shade].withValues(alpha: opacity);
      canvas.drawRawPoints(ui.PointMode.points, Float32List.sublistView(_buffers[shade], 0, counts[shade] * 2), paint);
    }
  }

  @override
  bool shouldRepaint(_AthletePainter old) => old.from != from || old.to != to || old.picture != picture || old.mirrored != mirrored;
}
