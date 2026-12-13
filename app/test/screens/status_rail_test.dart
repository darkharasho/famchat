import 'package:famchat/screens/chats/status_rail.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

MediaQueryData screen(Size size, EdgeInsets padding) => MediaQueryData(size: size, padding: padding);

void main() {
  test("iPhone Duo's outer screen: the status column down the right is a rail", () {
    expect(statusRailWidth(screen(const Size(466, 678), const EdgeInsets.only(right: 100))), 100);
  });

  test('an iPhone held sideways (the Dynamic Island on one side) is not', () {
    expect(statusRailWidth(screen(const Size(932, 430), const EdgeInsets.only(left: 59, right: 59, bottom: 21))), isNull);
    expect(statusRailWidth(screen(const Size(932, 430), const EdgeInsets.only(right: 59))), isNull);
  });

  test('an upright phone with only top and bottom insets is not', () {
    expect(statusRailWidth(screen(const Size(430, 932), const EdgeInsets.only(top: 59, bottom: 34))), isNull);
  });

  test('a narrow side inset on an upright screen is not', () {
    expect(statusRailWidth(screen(const Size(466, 678), const EdgeInsets.only(right: 20))), isNull);
  });
}
