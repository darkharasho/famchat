import 'package:clock/clock.dart';
import 'package:famchat/push/local_notifier_io.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';

/// Records the plugin calls DesktopLocalNotifier makes.
class FakePlugin implements FlutterLocalNotificationsPlugin {
  FakePlugin({this.initialized = true});

  /// What initialize() returns. The macOS plugin returns the permission result there, which is
  /// false when initialize asks for no permissions (DesktopLocalNotifier asks separately).
  final bool initialized;
  final calls = <String>[];
  late final mac = FakeMacPlugin(calls);

  @override
  Future<bool?> initialize({
    required InitializationSettings settings,
    DidReceiveNotificationResponseCallback? onDidReceiveNotificationResponse,
    DidReceiveBackgroundNotificationResponseCallback? onDidReceiveBackgroundNotificationResponse,
  }) async => initialized;

  @override
  T? resolvePlatformSpecificImplementation<T extends FlutterLocalNotificationsPlatform>() => mac is T ? mac as T : null;

  @override
  Future<NotificationAppLaunchDetails?> getNotificationAppLaunchDetails() async {
    calls.add('launchDetails');
    return null;
  }

  @override
  Future<void> cancel({required int id, String? tag}) async => calls.add('cancel $id');

  @override
  Future<void> show({
    required int id,
    String? title,
    String? body,
    NotificationDetails? notificationDetails,
    String? payload,
  }) async => calls.add('show $id $body');

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeMacPlugin implements MacOSFlutterLocalNotificationsPlugin {
  FakeMacPlugin(this.calls);
  final List<String> calls;

  @override
  Future<bool?> requestPermissions({
    bool sound = false,
    bool alert = false,
    bool badge = false,
    bool provisional = false,
    bool critical = false,
    bool providesAppNotificationSettings = false,
  }) async {
    calls.add('requestPermissions alert=$alert badge=$badge sound=$sound');
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  Future<FakePlugin> showTwice(TargetPlatform platform) async {
    final plugin = FakePlugin();
    final n = DesktopLocalNotifier(plugin: plugin, platform: platform);
    await n.init((_) {});
    await n.show(id: 7, title: 'Amanda', body: 'one', route: '/chats/c');
    await n.show(id: 7, title: 'Amanda', body: 'two', route: '/chats/c');
    return plugin;
  }

  test('Linux closes the chat\'s last notification first, so Plasma pops the new one up', () async {
    // A Notify that replaces an existing notification only updates it in Plasma's history.
    final plugin = await showTwice(TargetPlatform.linux);
    expect(plugin.calls, ['cancel 7', 'show 7 one', 'cancel 7', 'show 7 two']);
  });

  test('macOS and Windows replace in place', () async {
    for (final p in [TargetPlatform.macOS, TargetPlatform.windows]) {
      final plugin = await showTwice(p);
      expect(plugin.calls, ['launchDetails', 'show 7 one', 'show 7 two'], reason: '$p');
    }
  });

  test('macOS asks for permission and notifies although initialize asked for none', () async {
    // The macOS plugin's initialize returns false when it requests no permissions; that once left
    // the notifier unready, so FamChat never asked macOS and never showed a notification.
    final plugin = FakePlugin(initialized: false);
    final n = DesktopLocalNotifier(plugin: plugin, platform: TargetPlatform.macOS);
    await n.init((_) {});
    expect(await n.requestPermission(), isTrue);
    await n.show(id: 7, title: 'Amanda', body: 'one', route: '/chats/c');
    expect(plugin.calls, ['launchDetails', 'requestPermissions alert=true badge=true sound=true', 'show 7 one']);
  });

  test('Linux skips a repeat Plasma would reject, keeping the one on screen', () async {
    // Plasma refuses a notification with the same text as the last one within a second
    // (ExcessNotificationGeneration); closing the chat's notification first would leave none.
    final plugin = FakePlugin();
    final n = DesktopLocalNotifier(plugin: plugin, platform: TargetPlatform.linux);
    await n.init((_) {});
    final t0 = DateTime(2026, 12, 10, 12);
    Future<void> showAt(Duration after, String body) =>
        withClock(Clock.fixed(t0.add(after)), () => n.show(id: 7, title: 'Amanda', body: body, route: '/chats/c'));
    await showAt(Duration.zero, 'New message');
    await showAt(const Duration(milliseconds: 400), 'New message');
    await showAt(const Duration(milliseconds: 600), 'something else');
    await showAt(const Duration(seconds: 3), 'something else');
    expect(plugin.calls, [
      'cancel 7', 'show 7 New message',
      'cancel 7', 'show 7 something else',
      'cancel 7', 'show 7 something else',
    ]);
  });
}
