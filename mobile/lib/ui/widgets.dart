import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';

import 'theme.dart';

bool reduceMotion(BuildContext context) =>
    MediaQuery.disableAnimationsOf(context);

/// Keeps a screen's content to a readable width on tablets and in landscape.
class Readable extends StatelessWidget {
  final Widget child;
  final double maxWidth;
  const Readable({super.key, required this.child, this.maxWidth = 720});
  @override
  Widget build(BuildContext context) => Center(
    child: ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: child,
    ),
  );
}

/// A bundled photo, decoded at the size it is shown.
class Photo extends StatelessWidget {
  final String asset;
  final Alignment alignment;
  const Photo(this.asset, {super.key, this.alignment = Alignment.center});
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) {
      final dpr = MediaQuery.devicePixelRatioOf(context);
      final w = c.maxWidth.isFinite ? (c.maxWidth * dpr).round() : null;
      // The cool teal grade is baked into the bundled JPEGs (see assets/photos/CREDITS.md),
      // so no per-image filter layer is drawn at runtime.
      return Image.asset(
        asset,
        fit: BoxFit.cover,
        alignment: alignment,
        cacheWidth: w,
        gaplessPlayback: true,
        excludeFromSemantics: true,
        errorBuilder: (_, _, _) => const ColoredBox(color: PC.teal),
      );
    },
  );
}

/// Photo that fades into ink at the bottom, with content laid over the dark part.
class PhotoPanel extends StatelessWidget {
  final String asset;
  final Widget child;
  final double radius;
  final Alignment photoAlignment;
  final double fadeFrom;
  const PhotoPanel({
    super.key,
    required this.asset,
    required this.child,
    this.radius = 28,
    this.photoAlignment = Alignment.center,
    this.fadeFrom = 0.25,
  });
  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(radius),
    child: Stack(
      fit: StackFit.expand,
      children: [
        Photo(asset, alignment: photoAlignment),
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              // Text sits on the lower part: a little below the fade start the scrim is
              // already ~72% ink, so frost and haze text hold 4.5:1 even on a bright photo.
              stops: [0, fadeFrom, fadeFrom + (1 - fadeFrom) * 0.45, 1],
              colors: [
                PC.ink.withValues(alpha: 0.35),
                PC.ink.withValues(alpha: 0.05),
                PC.ink.withValues(alpha: 0.72),
                PC.ink.withValues(alpha: 0.96),
              ],
            ),
          ),
        ),
        child,
      ],
    ),
  );
}

/// Frosted pill: a chip that sits on photos (skill picker, live overlay).
class GlassPill extends StatelessWidget {
  final Widget child;
  final bool selected;
  final VoidCallback? onTap;
  final EdgeInsets padding;
  const GlassPill({
    super.key,
    required this.child,
    this.selected = false,
    this.onTap,
    this.padding = const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
  });
  @override
  Widget build(BuildContext context) {
    final body = AnimatedContainer(
      duration: reduceMotion(context)
          ? Duration.zero
          : const Duration(milliseconds: 180),
      curve: Curves.easeOutCubic,
      padding: padding,
      decoration: ShapeDecoration(
        color: selected ? PC.frost : PC.glassFill,
        shape: StadiumBorder(
          side: BorderSide(color: selected ? PC.frost : PC.glassStrokeStrong),
        ),
      ),
      child: DefaultTextStyle.merge(
        style: TextStyle(
          color: selected ? PC.ink : PC.frost,
          fontWeight: FontWeight.w600,
          fontSize: TS.body,
        ),
        child: IconTheme.merge(
          data: IconThemeData(color: selected ? PC.ink : PC.frost, size: 18),
          child: child,
        ),
      ),
    );
    return Semantics(
      button: onTap != null,
      selected: selected,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(100),
        child: BackdropFilter.grouped(
          filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: onTap,
              customBorder: const StadiumBorder(),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Center(widthFactor: 1, child: body),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class Heading extends StatelessWidget {
  final String title, subtitle;
  const Heading(this.title, this.subtitle, {super.key});
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Semantics(
        header: true,
        label: title,
        excludeSemantics: true,
        child: Text(title.toUpperCase(), style: display(TS.displayM)),
      ),
      const SizedBox(height: 8),
      Text(
        subtitle,
        style: const TextStyle(
          color: PC.haze,
          fontSize: TS.bodyLarge,
          height: 1.4,
        ),
      ),
    ],
  );
}

/// Form label above a control.
class Label extends StatelessWidget {
  final String text;
  const Label(this.text, {super.key});
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Text(
      text,
      style: const TextStyle(
        color: PC.haze,
        fontSize: TS.body,
        fontWeight: FontWeight.w600,
      ),
    ),
  );
}

/// Section heading inside a screen.
class SectionTitle extends StatelessWidget {
  final String text;
  final Widget? trailing;
  const SectionTitle(this.text, {super.key, this.trailing});
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 28, bottom: 12),
    child: Row(
      children: [
        Expanded(
          child: Semantics(
            header: true,
            child: Text(
              text,
              style: const TextStyle(
                fontSize: TS.titleLarge,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
        ?trailing,
      ],
    ),
  );
}

class SelectTile extends StatelessWidget {
  final bool selected;
  final VoidCallback onTap;
  final Widget child;
  const SelectTile({
    super.key,
    required this.selected,
    required this.onTap,
    required this.child,
  });
  @override
  Widget build(BuildContext context) => Material(
    color: selected ? PC.frost : PC.panel,
    shape: StadiumBorder(
      side: BorderSide(color: selected ? PC.frost : PC.hairline),
    ),
    child: InkWell(
      customBorder: const StadiumBorder(),
      onTap: onTap,
      child: DefaultTextStyle.merge(
        style: TextStyle(color: selected ? PC.ink : PC.frost),
        child: child,
      ),
    ),
  );
}

/// Segmented pill choice. Follows the system font size: the pills grow with the text, and
/// at very large sizes the options stack instead of shrinking their labels.
class Choice extends StatelessWidget {
  final Map<String, String> options;
  final String value;
  final ValueChanged<String> onChanged;

  /// The group's name for screen readers ("Level: Beginner, selected").
  final String? label;
  const Choice({
    super.key,
    required this.options,
    required this.value,
    required this.onChanged,
    this.label,
  });

  Widget _option(MapEntry<String, String> e) => Semantics(
    selected: value == e.key,
    checked: value == e.key,
    inMutuallyExclusiveGroup: true,
    button: true,
    label: label == null ? e.value : '$label: ${e.value}',
    excludeSemantics: true,
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 52),
      child: SelectTile(
        selected: value == e.key,
        onTap: () => onChanged(e.key),
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
            child: Text(
              e.value,
              textAlign: TextAlign.center,
              softWrap: false,
              style: const TextStyle(
                fontWeight: FontWeight.w600,
                fontSize: TS.body,
              ),
            ),
          ),
        ),
      ),
    ),
  );

  /// True when every label fits on one line in its share of [width] (never break a word).
  bool _fitsInRow(BuildContext context, double width) {
    final per =
        width / options.length -
        8 -
        20; // row gutter and the pill's own padding
    final scaler = MediaQuery.textScalerOf(context);
    for (final v in options.values) {
      final tp = TextPainter(
        text: TextSpan(
          text: v,
          style: const TextStyle(
            fontFamily: 'Poppins',
            fontWeight: FontWeight.w600,
            fontSize: TS.body,
          ),
        ),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      final w = tp.width;
      tp.dispose();
      if (w > per) return false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) =>
      LayoutBuilder(builder: (context, c) => _build(context, c.maxWidth));

  Widget _build(BuildContext context, double width) {
    if (MediaQuery.textScalerOf(context).scale(1) > 1.3 ||
        !_fitsInRow(context, width)) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final e in options.entries)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: _option(e),
            ),
        ],
      );
    }
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // The gap only goes between pills, so the outer pills line up with the content edge.
          for (final (i, e) in options.entries.indexed) ...[
            if (i > 0) const SizedBox(width: 8),
            Expanded(child: _option(e)),
          ],
        ],
      ),
    );
  }
}

/// Icon in a hairline ring, then a title and a line of text.
class Tip extends StatelessWidget {
  final IconData icon;
  final String title, text;
  const Tip(this.icon, this.title, this.text, {super.key});
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 46,
          height: 46,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: PC.ring),
          ),
          child: Icon(icon, color: PC.ice, size: 22),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: TS.title,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (text.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    text,
                    style: const TextStyle(
                      color: PC.haze,
                      fontSize: TS.body,
                      height: 1.4,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    ),
  );
}

Color scoreColor(double? v) =>
    v == null ? PC.mist : (v >= 80 ? PC.good : (v >= 60 ? PC.warn : PC.bad));

/// A score as a row of capsules (filled share = score), like a level meter.
class MetricBar extends StatelessWidget {
  final String label;
  final double? value;
  const MetricBar(this.label, this.value, {super.key});
  @override
  Widget build(BuildContext context) {
    final v = value;
    const cells = 10;
    final lit = v == null ? 0 : (v / 100 * cells).round().clamp(0, cells);
    return Semantics(
      label: '$label ${v == null ? 'not scored' : v.round()}',
      excludeSemantics: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: const TextStyle(color: PC.haze, fontSize: TS.body),
                ),
              ),
              Text(
                v == null ? '–' : v.round().toString(),
                style: numerals(TS.statXS),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              for (var i = 0; i < cells; i++)
                Expanded(
                  child: Container(
                    height: 22,
                    margin: EdgeInsets.only(right: i == cells - 1 ? 0 : 4),
                    decoration: BoxDecoration(
                      color: i < lit
                          ? Color.lerp(PC.steel, PC.ice, i / cells)
                          : PC.raised,
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Text that keeps every word: the largest size (down to [minSize]) at which it fits in
/// [maxLines] at the current system text scale. Used for names over photos, where an
/// ellipsis would hide what the card is.
class FitText extends StatelessWidget {
  final String text;
  final TextStyle style;
  final int maxLines;
  final double minSize;
  const FitText(this.text, {super.key, required this.style, this.maxLines = 2, this.minSize = 12});

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, c) {
        final scaler = MediaQuery.textScalerOf(context);
        var size = style.fontSize ?? 14;
        while (size > minSize) {
          final tp = TextPainter(
            text: TextSpan(text: text, style: style.copyWith(fontSize: size)),
            textDirection: TextDirection.ltr,
            textScaler: scaler,
            maxLines: maxLines,
          )..layout(maxWidth: c.maxWidth);
          final fits = !tp.didExceedMaxLines && tp.width <= c.maxWidth;
          tp.dispose();
          if (fits) break;
          size -= 1;
        }
        return Text(text, style: style.copyWith(fontSize: size), maxLines: maxLines, overflow: TextOverflow.ellipsis);
      });
}
