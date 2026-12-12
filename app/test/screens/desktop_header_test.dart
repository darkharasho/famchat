import 'package:famchat/screens/settings_screen.dart';
import 'package:famchat/window/title_bar.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/chat_harness.dart';
import '../support/fake_chat_backend.dart';

void main() {
  late FakeChatBackend backend;
  late TestDevice alice;

  setUp(() async {
    backend = FakeChatBackend();
    alice = await backend.addUser('Alice');
  });

  // The Linux app's own title bar, 38 high. The override is reset inside the
  // test body: the binding checks it before any tear-down runs.
  void linuxTest(String description, Size window, Future<void> Function(WidgetTester tester) body) {
    chatTestWidgets(description, (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      try {
        setWindow(tester, window);
        await pumpChatApp(tester, alice);
        await settle(tester);
        await body(tester);
        await tester.pumpWidget(const SizedBox());
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }

  Rect search(WidgetTester tester) => tester.getRect(find.byKey(const Key('list-search')));

  linuxTest('beside a conversation the list header sits in the title bar row', const Size(1200, 800), (tester) async {
    // At the window's top, with the usual margin above it rather than the bar.
    expect(search(tester).top, 12);
    // The bar starts past the list, its title over the conversation.
    expect(TitleBarSidebar.width.value, greaterThan(0));
    expect(tester.getRect(find.byType(AppTitleBar)).left, TitleBarSidebar.width.value);
    expect(tester.getCenter(find.text('FamChat')).dx, greaterThan(TitleBarSidebar.width.value));

    // A screen over the list takes the whole bar back.
    await tester.tap(find.byTooltip('Settings'));
    await settle(tester);
    expect(find.byType(SettingsScreen), findsOneWidget);
    expect(TitleBarSidebar.width.value, 0);
    expect(tester.getRect(find.byType(AppTitleBar)).left, 0);

    await tester.pageBack();
    await settle(tester);
    expect(TitleBarSidebar.width.value, greaterThan(0));
    await tester.tap(find.byKey(const Key('list-search')));
    await settle(tester);
    expect(find.byKey(const Key('list-search')), findsNothing);
  });

  linuxTest('a narrow window keeps the header below the bar', const Size(500, 800), (tester) async {
    expect(search(tester).top, greaterThan(AppTitleBar.linuxHeight));
    expect(TitleBarSidebar.width.value, 0);
  });
}
