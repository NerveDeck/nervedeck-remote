/// What a deck is drawn on: the mode's plain colour, or the picture its computer chose for this
/// phone. Over a picture a light scrim keeps the keys readable; in landscape the portrait picture
/// is turned to fill the screen uncropped.
library;

import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'common.dart';

class DeckBackground extends StatelessWidget {
  const DeckBackground(this.picture, {super.key});
  final File? picture;

  @override
  Widget build(BuildContext context) {
    final t = ThemeScope.of(context);
    final picture = this.picture;
    if (picture == null) return ColoredBox(color: t.deck);
    return RepaintBoundary(
      child: ColoredBox(
        color: t.deck,
        child: LayoutBuilder(builder: (context, box) {
          final landscape = box.maxWidth > box.maxHeight;
          return Stack(fit: StackFit.expand, children: [
            RotatedBox(
              quarterTurns: landscape ? 3 : 0,
              child: Image.file(picture, fit: BoxFit.cover, gaplessPlayback: true),
            ),
            ColoredBox(color: t.bg.withValues(alpha: 0.25)),
          ]);
        }),
      ),
    );
  }
}
