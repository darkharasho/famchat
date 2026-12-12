import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../theme/tokens.dart';

/// Which side of a bubble its tail curls out of, if any.
enum BubbleTail { none, left, right }

/// A message bubble: a rounded rectangle whose last bubble in a run curls a tail out of its bottom
/// corner on the sender's side. The tail hangs [tailWidth] outside the box, so leave that much room
/// beside the bubble. Inside a run the sender's side corners tighten to [Radii.xs].
class BubbleBorder extends OutlinedBorder {
  const BubbleBorder({
    super.side,
    this.tail = BubbleTail.none,
    this.mine = false,
    this.firstInRun = true,
    this.radius = Radii.lg,
  });

  /// How far the tail reaches past the bubble's side.
  static const tailWidth = 6.0;

  final BubbleTail tail;

  /// The sender's side: right for your own messages, left for everyone else's.
  final bool mine;

  /// The top of a run keeps a full corner on the sender's side; bubbles below it sit tight to it.
  final bool firstInRun;
  final double radius;

  @override
  EdgeInsetsGeometry get dimensions => EdgeInsets.all(side.strokeInset);

  @override
  BubbleBorder copyWith({BorderSide? side, BubbleTail? tail, bool? mine, bool? firstInRun, double? radius}) => BubbleBorder(
        side: side ?? this.side,
        tail: tail ?? this.tail,
        mine: mine ?? this.mine,
        firstInRun: firstInRun ?? this.firstInRun,
        radius: radius ?? this.radius,
      );

  @override
  ShapeBorder scale(double t) => copyWith(side: side.scale(t), radius: radius * t);

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) => _path(rect.deflate(side.strokeInset));

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) => _path(rect);

  Path _path(Rect r) {
    final big = math.min(radius, r.shortestSide / 2);
    final small = math.min(Radii.xs, big);
    // The sender's side: full at the top of a run, tight below it; the bottom corner on that side
    // is either the tail or tight (more of the run follows).
    final senderTop = firstInRun ? big : small;
    final senderBottom = tail == BubbleTail.none ? small : big;
    final tl = mine ? big : senderTop;
    final tr = mine ? senderTop : big;
    final bl = mine ? big : senderBottom;
    final br = mine ? senderBottom : big;
    // Traced corner by corner rather than added as a rounded rectangle: Impeller fills a rounded
    // rectangle on its own fast path, which maps a gradient wrongly (your own messages jumped to
    // the gradient's end colour partway across).
    if (tail == BubbleTail.none) {
      return Path()
        ..moveTo(r.left + tl, r.top)
        ..lineTo(r.right - tr, r.top)
        ..arcToPoint(Offset(r.right, r.top + tr), radius: Radius.circular(tr))
        ..lineTo(r.right, r.bottom - br)
        ..arcToPoint(Offset(r.right - br, r.bottom), radius: Radius.circular(br))
        ..lineTo(r.left + bl, r.bottom)
        ..arcToPoint(Offset(r.left, r.bottom - bl), radius: Radius.circular(bl))
        ..lineTo(r.left, r.top + tl)
        ..arcToPoint(Offset(r.left + tl, r.top), radius: Radius.circular(tl))
        ..close();
    }

    // Drawn as a right-hand tail, then mirrored for the left. The outline runs down the side,
    // sweeps out (concave) to a soft tip level with the bottom, then scoops back into the bottom
    // edge a little above it: the curl.
    final l = r.left, t = r.top, rt = r.right, b = r.bottom;
    final cTop = senderTop; // the tail is always on the sender's side
    final cFar = big; // the far side's corners
    final reach = math.min(18.0, r.height - cTop); // how far up the side the curl starts
    final back = math.min(18.0, r.width - cFar); // where it rejoins the bottom edge
    final path = Path()
      ..moveTo(l + cFar, t)
      ..lineTo(rt - cTop, t)
      ..arcToPoint(Offset(rt, t + cTop), radius: Radius.circular(cTop))
      ..lineTo(rt, b - reach)
      ..cubicTo(rt, b - reach * 0.33, rt + tailWidth * 0.33, b - 0.5, rt + tailWidth, b)
      ..cubicTo(rt + tailWidth * 0.4, b + 0.2, rt - 2, b - 2.6, rt - back * 0.33, b - 3)
      ..cubicTo(rt - back * 0.5, b - 3.2, rt - back * 0.66, b, rt - back, b)
      ..lineTo(l + cFar, b)
      ..arcToPoint(Offset(l, b - cFar), radius: Radius.circular(cFar))
      ..lineTo(l, t + cFar)
      ..arcToPoint(Offset(l + cFar, t), radius: Radius.circular(cFar))
      ..close();
    if (tail == BubbleTail.right) return path;
    // Mirror about the box's centre line.
    final m = Matrix4.identity()
      ..translateByDouble(l + rt, 0, 0, 1)
      ..scaleByDouble(-1, 1, 1, 1);
    return path.transform(m.storage);
  }

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {
    if (side.style == BorderStyle.none || side.width == 0) return;
    // Centre the stroke on the outline, inset so it stays inside the box like Border.all.
    canvas.drawPath(_path(rect.deflate(side.width / 2)), side.toPaint());
  }

  @override
  bool operator ==(Object other) =>
      other is BubbleBorder &&
      other.side == side &&
      other.tail == tail &&
      other.mine == mine &&
      other.firstInRun == firstInRun &&
      other.radius == radius;

  @override
  int get hashCode => Object.hash(side, tail, mine, firstInRun, radius);
}
