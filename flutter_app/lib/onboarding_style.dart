import 'package:flutter/material.dart';

import 'theme.dart';

const trainingHeroAsset = 'assets/branding/training-hero.png';

class TrainingHero extends StatelessWidget {
  const TrainingHero({super.key, required this.height, this.showBrand = false});
  final double height;
  final bool showBrand;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: height,
    width: double.infinity,
    child: Stack(
      fit: StackFit.expand,
      children: glassEdition
          ? [
              const GlassHeroArtwork(),
              if (showBrand)
                const Align(
                  alignment: Alignment(0, .15),
                  child: GlassBrandMark(size: 76),
                ),
            ]
          : [
              const ColoredBox(color: navy),
              Image.asset(
                trainingHeroAsset,
                fit: BoxFit.cover,
                alignment: const Alignment(0.12, -0.3),
                excludeFromSemantics: true,
                errorBuilder: (_, _, _) => const SizedBox.shrink(),
              ),
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: [0, 0.26, 0.60, 1],
                    colors: [
                      const Color(0xAA0B1222),
                      const Color(0x000B1222),
                      const Color(0x0D0B1222),
                      Theme.of(context).scaffoldBackgroundColor,
                    ],
                  ),
                ),
              ),
            ],
    ),
  );
}

class RoutineWordmark extends StatelessWidget {
  const RoutineWordmark({super.key, this.overPhoto = false});

  final bool overPhoto;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      if (glassEdition)
        const GlassBrandMark(size: 32)
      else
        Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(
            color: overPhoto ? electricBlue : context.colors.primary,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(
            Icons.bolt,
            size: 21,
            color: overPhoto ? Colors.white : context.colors.onPrimary,
          ),
        ),
      const SizedBox(width: 10),
      Flexible(
        child: Text(
          'MYROUTINE',
          style: TextStyle(
            color: overPhoto && !glassEdition
                ? Colors.white
                : context.colors.onSurface,
            fontSize: 15,
            fontWeight: FontWeight.w900,
            letterSpacing: 1.1,
          ),
        ),
      ),
    ],
  );
}

ButtonStyle get onboardingPrimary => FilledButton.styleFrom(
  backgroundColor: glassEdition ? const Color(0xFFE2D8FA) : electricBlue,
  foregroundColor: glassEdition ? const Color(0xFF24143E) : Colors.white,
  minimumSize: const Size(0, 54),
  shape: glassEdition
      ? const StadiumBorder()
      : RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
  textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
);

ButtonStyle onboardingOutline(BuildContext context) => OutlinedButton.styleFrom(
  foregroundColor: context.colors.onSurface,
  minimumSize: const Size(0, 52),
  shape: glassEdition
      ? const StadiumBorder()
      : RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
  side: BorderSide(color: context.colors.outlineVariant),
  textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
);
