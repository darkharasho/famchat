// Every family member gets one of eight hues, the same on every device: a stable hash of their
// user id (or a group's chat id) picks it.
import 'package:material_ui/material_ui.dart' show Color, HSLColor;

import 'contrast.dart';

typedef PersonColor = ({Color bg, Color fg});

/// Marigold, coral, hydrangea, fern, plum, sky, rose, teal.
const personHues = <Color>[
  Color(0xFFF0A93B),
  Color(0xFFE9765F),
  Color(0xFF5A53D2),
  Color(0xFF3F9A69),
  Color(0xFF8A4797),
  Color(0xFF54A9DC),
  Color(0xFFDB6191),
  Color(0xFF1E7880),
];

/// FNV-1a over the UTF-16 code units of [key], folded onto the hues.
int personHueIndex(String key) {
  var h = 0x811c9dc5;
  for (final unit in key.codeUnits) {
    h ^= unit;
    // h * 0x01000193 mod 2^32, split so every intermediate stays exact on the web.
    h = (h * 0x193 + ((h << 24) & 0xFFFFFFFF)) & 0xFFFFFFFF;
  }
  return h % personHues.length;
}

PersonColor personColor(String key) {
  final bg = personHues[personHueIndex(key)];
  return (bg: bg, fg: onColorFor(bg));
}

/// [key]'s hue as a text colour on [background]: darkened (on light rooms) or lightened (on dark
/// ones) just enough to read at 4.5:1, so a sender's name keeps their colour and stays legible.
Color personInk(String key, Color background) {
  final hue = personHues[personHueIndex(key)];
  final darken = luminance(background) > 0.18;
  var hsl = HSLColor.fromColor(hue);
  for (var i = 0; i < 40 && contrastRatio(hsl.toColor(), background) < 4.5; i++) {
    hsl = hsl.withLightness((hsl.lightness + (darken ? -0.02 : 0.02)).clamp(0.0, 1.0));
  }
  return hsl.toColor();
}
