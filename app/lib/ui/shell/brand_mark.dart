import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../state/app_info.dart';
import '../theme/theme.dart';

/// The Birdcoder mark: the bird-and-code-window tile from the canonical raster
/// (`assets/brand/app-icon.png`), rendered by `tool/make_app_icons.py` as
/// `assets/brand/mark.png` (the rounded tile) and `assets/brand/mark-mono.png`
/// (its flat silhouette).
///
/// - By default the tile as the launcher shows it, on light and dark pages alike.
/// - [color]: the silhouette in one flat tint (a quiet footer, white on a poster).
/// - [tile]: the launcher tile (splash, about, update); the same art at any size.
class BrandMark extends StatelessWidget {
  const BrandMark({super.key, this.size = 28, this.color, this.tile = false});

  /// Side of the square mark.
  final double size;

  /// A flat tint of the silhouette instead of the colour tile. Ignored on a tile.
  final Color? color;

  /// Draw the launcher tile (splash, about, update).
  final bool tile;

  /// Width / height of the mark.
  static const aspect = 1.0;

  /// The mark's visual centre: the centre of the square tile.
  static const visualCentre = Offset(0.5, 0.5);

  /// How far to move a mark of height [size] so its visual centre, not its box,
  /// sits on the centre of the space it is centred in.
  static Offset opticalShift(double size) => Offset.zero;

  /// The launcher tile's raster.
  static const tileAsset = 'assets/brand/mark.png';

  /// The flat silhouette's raster (white on transparent; tint with [color]).
  static const monoAsset = 'assets/brand/mark-mono.png';

  @override
  Widget build(BuildContext context) {
    final mono = !tile && color != null;
    return Semantics(
      label: AppInfo.wordmark,
      image: true,
      child: Image.asset(
        mono ? monoAsset : tileAsset,
        width: size * aspect,
        height: size,
        fit: BoxFit.contain,
        filterQuality: FilterQuality.high,
        color: mono ? color : null,
        colorBlendMode: mono ? BlendMode.srcIn : null,
        excludeFromSemantics: true,
      ),
    );
  }
}

/// The mark and a wordmark on one line.
///
/// Everything follows the word's size (0.95 × [height] by default, times the app's
/// text scale):
/// - the mark is [glyphScale] × the word's size tall;
/// - its visual centre ([BrandMark.visualCentre]) sits on the centre of the word's
///   main band: the x-height for a lowercase word (「birdcoder」), the cap height for
///   capitals (「Birdcoder」);
/// - [gapScale] × the word's size separates the mark from the word.
class BrandLockup extends StatelessWidget {
  const BrandLockup({
    super.key,
    this.height = 20,
    this.fontSize,
    this.label = AppInfo.wordmark,
    this.color,
    this.glyphColor,
    this.word,
  });

  /// The lockup's size; the word is set at 0.95 × this unless [fontSize] is given.
  final double height;

  /// The word's size, overriding the one derived from [height].
  final double? fontSize;

  final String label;

  /// The word's colour (default: onSurface).
  final Color? color;

  /// A flat tint of the silhouette instead of the colour tile.
  final Color? glyphColor;

  /// Drawn in place of [label] at the word's size (the drawer's online count);
  /// the mark still centres on [label]'s band.
  final Widget? word;

  /// Mark height / word size.
  static const glyphScale = 1.25;

  /// Gap between the mark and the word / word size.
  static const gapScale = 0.36;

  /// x-height and cap height of the system sans, in ems (Roboto: 1082 and 1456 of
  /// 2048 units).
  static const xHeight = 0.528;
  static const capHeight = 0.711;

  /// Height above the baseline of the line the mark centres on, for [label] set at
  /// [size].
  static double centreRise(String label, double size) =>
      (label.contains(RegExp('[a-z]')) ? xHeight : capHeight) * size / 2;

  /// Where the word starts, from the lockup's left edge, for a word drawn at [size]
  /// (after text scaling): mark width + gap.
  static double wordInset(double size) => size * glyphScale * BrandMark.aspect + size * gapScale;

  double get _size => fontSize ?? height * 0.95;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // The word's drawn size: the mark and the gap scale with the text.
    final drawn = MediaQuery.textScalerOf(context).scale(_size);
    final glyph = drawn * glyphScale;
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        _GlyphBaseline(
          // A baseline this far below the mark's top puts its visual centre on the
          // word's x-height (or cap-height) centre when the row aligns baselines.
          baseline: glyph * BrandMark.visualCentre.dy + centreRise(label, drawn),
          child: BrandMark(size: glyph, color: glyphColor),
        ),
        SizedBox(width: drawn * gapScale),
        word ??
            Text(
              label,
              style: AppType.wordmark(size: _size, color: color ?? scheme.onSurface),
            ),
      ],
    );
  }
}

/// Reports [baseline] as its child's alphabetic baseline.
class _GlyphBaseline extends SingleChildRenderObjectWidget {
  const _GlyphBaseline({required this.baseline, required super.child});

  final double baseline;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderGlyphBaseline(baseline);

  @override
  void updateRenderObject(BuildContext context, _RenderGlyphBaseline renderObject) {
    renderObject.baseline = baseline;
  }
}

class _RenderGlyphBaseline extends RenderProxyBox {
  _RenderGlyphBaseline(this._baseline);

  double _baseline;

  set baseline(double value) {
    if (value == _baseline) return;
    _baseline = value;
    markNeedsLayout();
  }

  @override
  double? computeDistanceToActualBaseline(TextBaseline baseline) => _baseline;

  @override
  double? computeDryBaseline(BoxConstraints constraints, TextBaseline baseline) => _baseline;
}
