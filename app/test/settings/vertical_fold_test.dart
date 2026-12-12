import 'dart:ui';

import 'package:famchat/settings/list_width.dart';
import 'package:flutter_test/flutter_test.dart';

DisplayFeature feature(Rect bounds, DisplayFeatureType type, DisplayFeatureState state) =>
    DisplayFeature(bounds: bounds, type: type, state: state);

void main() {
  // iPhone Duo's inner screen held like a book: about 951 × 669 points, creased down the middle.
  const duo = Size(951, 669);
  const crease = Rect.fromLTWH(475, 0, 0, 669);

  test('a half-open fold down the middle splits the panes', () {
    final fold = feature(crease, DisplayFeatureType.fold, DisplayFeatureState.postureHalfOpened);
    expect(verticalFold([fold], duo), crease);
  });

  test('a flat fold leaves the split to the divider', () {
    final fold = feature(crease, DisplayFeatureType.fold, DisplayFeatureState.postureFlat);
    expect(verticalFold([fold], duo), isNull);
  });

  test('a hinge between two screens always splits, gap and all', () {
    const gap = Rect.fromLTWH(540, 0, 34, 720);
    final hinge = feature(gap, DisplayFeatureType.hinge, DisplayFeatureState.unknown);
    expect(verticalFold([hinge], const Size(1114, 720)), gap);
  });

  test('a fold across the screen (tabletop) is not a split', () {
    final fold = feature(const Rect.fromLTWH(0, 334, 951, 0), DisplayFeatureType.fold,
        DisplayFeatureState.postureHalfOpened);
    expect(verticalFold([fold], duo), isNull);
  });

  test('a fold too near an edge for both panes is ignored', () {
    final fold = feature(const Rect.fromLTWH(700, 0, 0, 669), DisplayFeatureType.fold,
        DisplayFeatureState.postureHalfOpened);
    expect(verticalFold([fold], duo), isNull);
  });

  test('camera cutouts are not folds', () {
    final cutout = feature(const Rect.fromLTWH(0, 300, 40, 669), DisplayFeatureType.cutout,
        DisplayFeatureState.unknown);
    expect(verticalFold([cutout], duo), isNull);
  });
}
