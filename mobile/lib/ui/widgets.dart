import 'package:material_ui/material_ui.dart';

import 'theme.dart';

class Heading extends StatelessWidget {
  final String title, subtitle;
  const Heading(this.title, this.subtitle, {super.key});
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w800)),
        const SizedBox(height: 6),
        Text(subtitle, style: const TextStyle(color: PC.muted, fontSize: 15)),
      ]);
}

class Label extends StatelessWidget {
  final String text;
  const Label(this.text, {super.key});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(text.toUpperCase(), style: const TextStyle(color: PC.muted, fontSize: 12, letterSpacing: 1.2)),
      );
}

class SelectTile extends StatelessWidget {
  final bool selected;
  final VoidCallback onTap;
  final Widget child;
  const SelectTile({super.key, required this.selected, required this.onTap, required this.child});
  @override
  Widget build(BuildContext context) => Material(
        color: selected ? PC.signal.withValues(alpha: 0.18) : PC.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: selected ? PC.signal : Colors.transparent, width: 2),
        ),
        child: InkWell(borderRadius: BorderRadius.circular(14), onTap: onTap, child: child),
      );
}

class Choice extends StatelessWidget {
  final Map<String, String> options;
  final String value;
  final ValueChanged<String> onChanged;
  const Choice({super.key, required this.options, required this.value, required this.onChanged});
  @override
  Widget build(BuildContext context) => Row(children: [
        for (final e in options.entries)
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: SizedBox(
                height: 52,
                child: SelectTile(
                  selected: value == e.key,
                  onTap: () => onChanged(e.key),
                  child: Center(child: Text(e.value, style: const TextStyle(fontWeight: FontWeight.w600))),
                ),
              ),
            ),
          ),
      ]);
}

class Tip extends StatelessWidget {
  final IconData icon;
  final String title, text;
  const Tip(this.icon, this.title, this.text, {super.key});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 18),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, color: PC.signal, size: 28),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
              const SizedBox(height: 2),
              Text(text, style: const TextStyle(color: PC.muted)),
            ]),
          ),
        ]),
      );
}

class ScoreRing extends StatelessWidget {
  final String label;
  final double? value;
  final double size;
  const ScoreRing(this.label, this.value, {super.key, this.size = 92});
  @override
  Widget build(BuildContext context) {
    final v = value;
    final color = v == null ? PC.muted : (v >= 80 ? PC.good : (v >= 60 ? PC.warn : PC.bad));
    return Column(children: [
      SizedBox(
        width: size,
        height: size,
        child: Stack(fit: StackFit.expand, children: [
          CircularProgressIndicator(
            value: v == null ? 0 : (v / 100).clamp(0, 1),
            strokeWidth: 7,
            backgroundColor: PC.surface,
            color: color,
          ),
          Center(
            child: Text(v == null ? '–' : v.round().toString(),
                style: TextStyle(fontSize: size * 0.3, fontWeight: FontWeight.w800)),
          ),
        ]),
      ),
      const SizedBox(height: 6),
      Text(label, style: const TextStyle(color: PC.muted, fontSize: 13)),
    ]);
  }
}
