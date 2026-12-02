import 'package:flutter/material.dart';

const glassPreview = bool.fromEnvironment('MYROUTINE_GLASS');
const glassEdition = bool.fromEnvironment(
  'MYROUTINE_GLASS_UI',
  defaultValue: true,
);
const glassMidnight = Color(0xFF090A0F);
const glassLavender = Color(0xFFD5C4FA);

/// Places an ambient violet reflection behind an edition screen.
class GlassBackdrop extends StatelessWidget {
  const GlassBackdrop({
    super.key,
    required this.child,
    this.alignment = Alignment.topRight,
  });

  final Widget child;
  final Alignment alignment;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.scaffoldBackgroundColor,
        gradient: RadialGradient(
          center: alignment,
          radius: 1.1,
          colors: [
            Color.alphaBlend(
              theme.colorScheme.primary.withValues(alpha: dark ? .13 : .06),
              theme.scaffoldBackgroundColor,
            ),
            theme.scaffoldBackgroundColor,
          ],
          stops: const [0, .78],
        ),
      ),
      child: child,
    );
  }
}

/// A charcoal glass surface that keeps an ink layer for interactive content.
class GlassSurface extends StatelessWidget {
  const GlassSurface({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(18),
    this.highlighted = false,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dark = colors.brightness == Brightness.dark;
    const radius = BorderRadius.all(Radius.circular(22));
    final border = Color.alphaBlend(
      colors.primary.withValues(alpha: highlighted ? .24 : .04),
      colors.outlineVariant,
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color.alphaBlend(
              colors.primary.withValues(
                alpha: highlighted ? (dark ? .15 : .14) : .045,
              ),
              colors.surfaceContainerLow,
            ).withValues(alpha: dark ? .96 : .98),
            colors.surface.withValues(alpha: dark ? .84 : .94),
          ],
        ),
        boxShadow: [
          if (highlighted)
            BoxShadow(
              color: colors.primary.withValues(alpha: dark ? .12 : .07),
              blurRadius: 22,
              offset: const Offset(0, 6),
            ),
        ],
        border: Border.all(color: border),
      ),
      child: Material(
        color: Colors.transparent,
        shape: const RoundedRectangleBorder(borderRadius: radius),
        clipBehavior: Clip.antiAlias,
        child: Padding(padding: padding, child: child),
      ),
    );
  }
}

/// The MyRoutine dumbbell mark used on welcome and account screens.
class GlassBrandMark extends StatelessWidget {
  const GlassBrandMark({super.key, this.size = 52});

  final double size;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dark = colors.brightness == Brightness.dark;
    return ExcludeSemantics(
      child: SizedBox.square(
        dimension: size,
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(size * .24),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: dark
                  ? const [Color(0xFF645482), Color(0xFF262337)]
                  : const [Color(0xFFEBE2FF), Color(0xFFD4C5EB)],
            ),
            border: Border.all(
              color: dark ? const Color(0xFFDCCAFF) : const Color(0xFF8C69BC),
              width: size > 36 ? 1.5 : 1,
            ),
            boxShadow: [
              BoxShadow(
                color: colors.primary.withValues(alpha: dark ? .30 : .20),
                blurRadius: size * .40,
              ),
            ],
          ),
          child: CustomPaint(
            painter: _BrandDumbbell(
              dark ? const Color(0xFFF0E8FF) : const Color(0xFF42276E),
            ),
          ),
        ),
      ),
    );
  }
}

class _BrandDumbbell extends CustomPainter {
  const _BrandDumbbell(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 108, size.height / 108);
    canvas.translate(54, 54);
    canvas.rotate(-0.6981317);
    canvas.translate(-54, -54);
    final paint = Paint()..color = color;
    canvas.drawRect(const Rect.fromLTRB(37, 50, 71, 58), paint);
    for (final plate in const [
      Rect.fromLTRB(15, 46, 22, 62),
      Rect.fromLTRB(25, 36, 39, 72),
      Rect.fromLTRB(69, 36, 83, 72),
      Rect.fromLTRB(86, 46, 93, 62),
    ]) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(plate, const Radius.circular(4)),
        paint,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_BrandDumbbell oldDelegate) => color != oldDelegate.color;
}

/// Scalable lavender ribbon art for welcome and account transitions.
class GlassHeroArtwork extends StatelessWidget {
  const GlassHeroArtwork({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ExcludeSemantics(
      child: RepaintBoundary(
        child: CustomPaint(
          painter: _GlassRibbonPainter(
            theme.scaffoldBackgroundColor,
            theme.brightness == Brightness.dark,
          ),
          child: const SizedBox.expand(),
        ),
      ),
    );
  }
}

class _GlassRibbonPainter extends CustomPainter {
  const _GlassRibbonPainter(this.background, this.dark);

  final Color background;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final w = size.width;
    final h = size.height;
    final bounds = Offset.zero & size;
    final reflection = dark ? const Color(0xFFC7AAF5) : const Color(0xFF8F63CC);
    final upper = Path()
      ..moveTo(0, 0)
      ..lineTo(w * .79, 0)
      ..cubicTo(w * .60, h * .53, w * .13, h * .49, 0, h * .68)
      ..close();
    final lower = Path()
      ..moveTo(0, h * .90)
      ..cubicTo(w * .28, h * .51, w * .76, h * 1.11, w, h * .26)
      ..lineTo(w, h)
      ..lineTo(0, h)
      ..close();

    canvas.drawRect(bounds, Paint()..color = background);
    _glow(
      canvas,
      bounds,
      Offset(w * .87, h * .38),
      w * .54,
      reflection,
      dark ? .16 : .11,
    );
    _glow(
      canvas,
      bounds,
      Offset(w * .69, h * .85),
      w * .50,
      reflection,
      dark ? .17 : .12,
    );
    _ribbon(
      canvas,
      bounds,
      upper,
      reflection,
      begin: Alignment.topLeft,
      end: Alignment.bottomCenter,
    );
    _ribbon(
      canvas,
      bounds,
      lower,
      reflection,
      begin: Alignment.bottomRight,
      end: Alignment.centerLeft,
    );
    canvas.drawRect(
      bounds,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [background.withValues(alpha: 0), background],
          stops: const [.65, 1],
        ).createShader(bounds),
    );
  }

  void _glow(
    Canvas canvas,
    Rect bounds,
    Offset center,
    double radius,
    Color color,
    double opacity,
  ) {
    canvas.drawRect(
      bounds,
      Paint()
        ..shader = RadialGradient(
          colors: [
            color.withValues(alpha: opacity),
            color.withValues(alpha: 0),
          ],
        ).createShader(Rect.fromCircle(center: center, radius: radius)),
    );
  }

  void _ribbon(
    Canvas canvas,
    Rect bounds,
    Path path,
    Color color, {
    required Alignment begin,
    required Alignment end,
  }) {
    canvas.drawPath(
      path,
      Paint()
        ..shader = LinearGradient(
          begin: begin,
          end: end,
          colors: [
            color.withValues(alpha: dark ? .68 : .27),
            color.withValues(alpha: dark ? .17 : .10),
            color.withValues(alpha: 0),
          ],
          stops: const [0, .62, 1],
        ).createShader(bounds),
    );
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = .8
        ..shader = LinearGradient(
          begin: begin,
          end: end,
          colors: [
            color.withValues(alpha: dark ? .72 : .36),
            color.withValues(alpha: 0),
          ],
        ).createShader(bounds),
    );
  }

  @override
  bool shouldRepaint(_GlassRibbonPainter oldDelegate) =>
      oldDelegate.background != background || oldDelegate.dark != dark;
}
