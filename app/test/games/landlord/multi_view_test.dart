import 'package:famchat/games/landlord/landlord.dart';
import 'package:famchat/games/widgets/board_view.dart';
import 'package:famchat/games/widgets/landlord/landlord_log.dart';
import 'package:famchat/games/widgets/landlord/landlord_view.dart';
import 'package:famchat/theme/app_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers.dart';

const family = ['Mom', 'Dad', 'Sam', 'Grandma', 'Aunt Jo', 'Grandpa'];

void main() {
  test('log lines name whom a trade or an estate went to', () {
    const names = ['You', 'Dad', 'Sam'];
    String l(int a, LandlordEventKind k, {int? other, LandlordCard? card}) => landlordLog(LandlordEvent(a, k, other: other, card: card), names);
    expect(l(0, LandlordEventKind.offered, other: 2), 'You offered Sam a trade');
    expect(l(1, LandlordEventKind.offered, other: 0), 'Dad offered you a trade');
    expect(l(2, LandlordEventKind.accepted, other: 0), 'Sam accepted your trade');
    expect(l(0, LandlordEventKind.rejected, other: 1), "You rejected Dad's trade");
    expect(l(1, LandlordEventKind.bankrupt, other: 2), 'Dad went bankrupt; Sam takes everything');
    expect(l(1, LandlordEventKind.bankrupt), 'Dad went bankrupt; the bank takes back their properties');
    expect(l(1, LandlordEventKind.resigned), 'Dad left the game');
    expect(l(2, LandlordEventKind.drew, card: LandlordCard.luckPayOther50), 'Sam drew Luck: You lost a bet: pay each player \$50');
    // Two players read as before.
    expect(landlordLog(const LandlordEvent(1, LandlordEventKind.accepted, other: 0), const ['You', 'Mom']), 'Trade accepted');
  });

  group('view', () {
    late List<Map<String, Object?>> played;
    setUp(() => played = []);

    Widget host(Widget child, {Size size = const Size(360, 640), Brightness b = Brightness.light}) => MaterialApp(
      theme: buildTheme(b),
      home: Scaffold(body: Center(child: SizedBox(width: size.width, height: size.height, child: child))),
    );

    Widget view(LandlordBoard board, {int? mySeat = 0, Size size = const Size(360, 640), Brightness b = Brightness.light, bool thumbnail = false}) => host(
      BoardView(board: board, mySeat: mySeat, onPlay: played.add, thumbnail: thumbnail, names: [for (var s = 0; s < board.players; s++) s == mySeat ? 'You' : family[s]]),
      size: size,
      b: b,
    );

    testWidgets('3 to 6 players fit a phone and the desktop panel', (tester) async {
      tester.view.physicalSize = const Size(700, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      for (final n in [3, 4, 5, 6]) {
        for (final size in const [Size(360, 640), Size(360, 360), Size(560, 760)]) {
          for (final b in Brightness.values) {
            // Everyone on Start, and a crowd on one space.
            final board = LandlordBoard.seated(players: n, positions: [for (var s = 0; s < n; s++) s.isEven ? 0 : 6]);
            await tester.pumpWidget(view(board, size: size, b: b));
            expect(tester.takeException(), isNull, reason: '$n players at $size');
            for (var s = 0; s < n; s++) {
              expect(find.byKey(ValueKey('plate-$s')), findsOneWidget);
              expect(find.byKey(ValueKey('token-$s')), findsOneWidget);
            }
          }
        }
        await tester.pumpWidget(view(LandlordBoard.seated(players: n), thumbnail: true));
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets("whose turn, who's out, and seat colours", (tester) async {
      final board = LandlordBoard.seated(players: 4, turn: 2, out: {1}, cash: [1500, 0, 1500, 1500], owners: {6: 3});
      await tester.pumpWidget(view(board));
      expect(find.text("Sam's turn"), findsOneWidget);
      expect(find.byKey(const ValueKey('token-1')), findsNothing, reason: 'out players leave the board');
      final faded = tester.widget<Opacity>(find.descendant(of: find.byKey(const ValueKey('plate-1')), matching: find.byType(Opacity)).first);
      expect(faded.opacity, 0.4);
      expect(find.descendant(of: find.byKey(const ValueKey('plate-1')), matching: find.text('Out')), findsOneWidget);
      expect(find.byKey(const ValueKey('act-roll')), findsNothing, reason: 'not my turn');
      // Seat 3 (amber) owns Cedar Street: its bar is in their colour.
      final ctx = tester.element(find.byKey(const Key('space-6')));
      final bars = tester.widgetList<DecoratedBox>(find.descendant(of: find.byKey(const Key('space-6')), matching: find.byType(DecoratedBox)));
      expect(bars.any((d) => (d.decoration as BoxDecoration).color == landlordTokenColor(ctx, 3)), isTrue);
      expect(landlordTokenColor(ctx, 0), isNot(landlordTokenColor(ctx, 2)));
    });

    testWidgets('a spectator sees the table, no actions', (tester) async {
      await tester.pumpWidget(view(LandlordBoard.seated(players: 3), mySeat: null));
      expect(find.byKey(const ValueKey('act-roll')), findsNothing);
      expect(find.byKey(const Key('open-trade')), findsNothing);
    });

    testWidgets('the trade sheet chooses whom to trade with', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final board = LandlordBoard.seated(players: 3, owners: {1: 0, 6: 1, 8: 2});
      await tester.pumpWidget(view(board));
      await tester.tap(find.byKey(const Key('open-trade')));
      await tester.pumpAndSettle();
      expect(find.text('Offer a trade to Dad'), findsOneWidget);
      expect(find.byKey(const Key('get-6')), findsOneWidget);
      await tester.tap(find.byKey(const Key('trade-with-2')));
      await tester.pumpAndSettle();
      expect(find.text('Offer a trade to Sam'), findsOneWidget);
      expect(find.byKey(const Key('get-6')), findsNothing);
      await tester.tap(find.byKey(const Key('give-1')));
      await tester.tap(find.byKey(const Key('get-8')));
      await tester.pump();
      await tester.ensureVisible(find.byKey(const Key('trade-send')));
      await tester.tap(find.byKey(const Key('trade-send')));
      await tester.pumpAndSettle();
      expect(played, [
        {'a': 'offer', 'with': 2, 'give': {'cash': 0, 'spaces': [1], 'cards': 0}, 'get': {'cash': 0, 'spaces': [8], 'cards': 0}},
      ]);
      expect(board.play(played.single), isNotNull);
    });

    testWidgets("someone else's trade, as a third player", (tester) async {
      final board = act(LandlordBoard.seated(players: 3, owners: {1: 0, 8: 2}), 'offer', {'with': 2, 'give': {'spaces': [1]}, 'get': {'cash': 100}});
      await tester.pumpWidget(view(board, mySeat: 1));
      expect(find.text("Sam is considering Mom's offer"), findsOneWidget);
      expect(find.text('Mom gives Acorn Lane · Sam gives \$100'), findsOneWidget);
      await tester.pumpWidget(view(board, mySeat: 2));
      expect(find.byKey(const ValueKey('act-accept')), findsOneWidget);
    });

    testWidgets('the winner is named', (tester) async {
      final won = LandlordBoard.seated(players: 3, out: {0}).resign(2) as LandlordBoard;
      await tester.pumpWidget(view(won));
      expect(find.text('Dad won'), findsOneWidget);
    });
  });
}
