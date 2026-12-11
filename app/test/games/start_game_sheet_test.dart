import 'package:famchat/chat/db/chat_db.dart';
import 'package:famchat/chat/providers.dart';
import 'package:famchat/games/providers.dart';
import 'package:famchat/games/rules.dart';
import 'package:famchat/games/widgets/start_game_sheet.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  Future<Object?> pick(
    WidgetTester tester,
    Future<void> Function() act, {
    int? group,
  }) async {
    Object? result;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          gamesProvider('c').overrideWithValue(const []),
          if (group != null) ...[
            chatProvider.overrideWith(
              (ref, id) => Stream.value(
                const ChatRow(
                  id: 'c',
                  kind: 'group',
                  createdBy: 'A',
                  currentEpoch: 1,
                  epochReady: true,
                  markedUnread: false,
                  lastSeq: 0,
                  createdAt: 0,
                  myLastReadSeq: 0,
                  syncedSeq: 0,
                ),
              ),
            ),
            membersProvider.overrideWith(
              (ref, id) => Stream.value([
                for (var i = 0; i < group; i++)
                  MemberRow(
                    chatId: 'c',
                    userId: 'u$i',
                    joinedSeq: 0,
                    lastReadSeq: 0,
                  ),
              ]),
            ),
          ],
        ],
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async =>
                    result = await showModalBottomSheet<Object>(
                      context: context,
                      isScrollControlled: true,
                      builder: (_) => const StartGameSheet(chatId: 'c'),
                    ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await act();
    await tester.pumpAndSettle();
    return result;
  }

  testWidgets('checkers starts with mandatory jumps by default', (
    tester,
  ) async {
    final r = await pick(tester, () async {
      expect(find.text('If you can jump, you have to'), findsOneWidget);
      await tester.tap(find.text('Checkers'));
    });
    expect(r, isA<StartChoice>());
    expect((r! as StartChoice).type, GameType.checkers);
    expect((r as StartChoice).optionalJumps, isFalse);
  });

  testWidgets('the chip makes jumps optional', (tester) async {
    final r = await pick(tester, () async {
      await tester.tap(find.byKey(const Key('optional-jumps')));
      await tester.pump();
      expect(find.text('Jumps are optional'), findsOneWidget);
      await tester.tap(find.text('Checkers'));
    });
    expect((r! as StartChoice).optionalJumps, isTrue);
  });

  testWidgets('other games never carry the rule', (tester) async {
    final r = await pick(tester, () async {
      await tester.tap(find.byKey(const Key('optional-jumps')));
      await tester.pump();
      await tester.tap(find.text('Chess'));
    });
    expect((r! as StartChoice).type, GameType.chess);
    expect((r as StartChoice).optionalJumps, isFalse);
  });

  testWidgets('the War chip plays to the whole deck', (tester) async {
    final r = await pick(tester, () async {
      await tester.tap(find.byKey(const Key('whole-deck')));
      await tester.pump();
      expect(
        find.text('Flip cards, higher wins. Play until someone has them all'),
        findsOneWidget,
      );
      await tester.tap(find.text('War'));
    });
    expect((r! as StartChoice).type, GameType.war);
    expect((r as StartChoice).wholeDeck, isTrue);
    expect(r.optionalJumps, isFalse);
  });

  testWidgets('the War chip lets a 2 beat an ace', (tester) async {
    final r = await pick(tester, () async {
      await tester.tap(find.byKey(const Key('twos-beat-aces')));
      await tester.pump();
      expect(find.text('Flip cards, higher wins. Most cards after one deck. A 2 beats an ace'), findsOneWidget);
      await tester.tap(find.text('War'));
    });
    expect((r! as StartChoice).twosBeatAces, isTrue);
    expect((r as StartChoice).wholeDeck, isFalse);
  });

  testWidgets('a group chat offers only the games for more than two', (
    tester,
  ) async {
    final r = await pick(group: 4, tester, () async {
      expect(find.text('Chess'), findsNothing);
      expect(find.text('War'), findsNothing);
      expect(find.text('Go Fish'), findsOneWidget);
      expect(find.text('Dots and Boxes'), findsOneWidget);
      expect(find.text('Landlord'), findsOneWidget);
      expect(find.text('Everyone plays'), findsNWidgets(2));
      await tester.tap(find.text('Go Fish'));
    });
    expect((r! as StartChoice).type, GameType.gofish);
  });

  testWidgets('a group too big for a game can\'t start it', (tester) async {
    final r = await pick(group: 7, tester, () async {
      expect(find.text('Up to 6 players'), findsNWidgets(3));
      await tester.tap(find.text('Go Fish'));
    });
    expect(r, isNull);
  });

  test('group seats put me first, then the others in order', () {
    expect(groupSeats('b', ['a', 'b', 'c']), ['b', 'a', 'c']);
  });
}
