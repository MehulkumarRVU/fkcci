/// Picks the one cue to show and keeps it steady: problems (❌) beat warnings (⚠️) beat
/// praise; a different cue must stay on top for [hold] before it replaces the shown one.
class CueSelector {
  final Duration hold;
  String? _shown, _pending;
  Duration _pendingSince = Duration.zero;

  CueSelector({this.hold = const Duration(milliseconds: 400)});

  String? get shown => _shown;

  void reset() {
    _shown = null;
    _pending = null;
  }

  static int _rank(String m) => m.startsWith('❌') ? 0 : (m.startsWith('⚠️') ? 1 : 2);

  static String? top(List<String> feedback) {
    String? best;
    for (final m in feedback) {
      if (best == null || _rank(m) < _rank(best)) best = m;
    }
    return best;
  }

  String? update(List<String> feedback, Duration now) {
    final candidate = top(feedback);
    if (candidate == null || candidate == _shown) {
      _pending = null;
      return _shown;
    }
    if (_shown == null) return _shown = candidate;
    if (candidate != _pending) {
      _pending = candidate;
      _pendingSince = now;
    } else if (now - _pendingSince >= hold) {
      _shown = candidate;
      _pending = null;
    }
    return _shown;
  }
}
