import 'dart:convert';

import 'package:famchat/chat/db/chat_db.dart';
import 'package:famchat/chat/plaintext.dart';
import 'package:famchat/games/dots_and_boxes.dart';
import 'package:famchat/games/game_state.dart';
import 'package:famchat/games/rules.dart';
import 'package:famchat/games/widgets/board_view.dart';
import 'package:famchat/theme/app_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

DotsAndBoxesBoard start(int players) =>
    initialBoard(GameType.dotsandboxes, null, false, false, false, players)
        as DotsAndBoxesBoard;

DotsAndBoxesBoard play(DotsAndBoxesBoard b, int line) =>
    b.play({'line': line})! as DotsAndBoxesBoard;

DotsAndBoxesBoard resign(DotsAndBoxesBoard b, int seat) =>
    b.resign(seat) as DotsAndBoxesBoard;

/// Every line of a 5x5 board but [except].
Set<int> allBut(int except) => {
  for (var i = 0; i < 60; i++)
    if (i != except) i,
};

var _n = 0;

MessageRow row(String sender, Plaintext p, {String? id}) {
  _n++;
  return MessageRow(
    id: id ?? 'm$_n',
    chatId: 'c',
    seq: _n,
    senderUserId: sender,
    senderDeviceId: '$sender-d',
    kind: p.kind,
    body: jsonEncode(p.toJson()),
    targetId: p is MoveBody ? p.target : null,
    envelope: null,
    createdAt: _n,
    state: 'sent',
  );
}

void main() {
  group('engine, 3+ players', () {
    test('three or more play on 5x5 boxes, seat 0 first, no scores', () {
      for (final p in [3, 4, 6]) {
        final b = start(p);
        expect(b.players, p);
        expect(b.size, 5);
        expect(b.boxCount, 25);
        expect(b.lineCount, 60);
        expect(b.seat, 0);
        expect(b.seatScores, List.filled(p, 0));
        expect(b.outcome, isNull);
        expect(b.drawOffers, isFalse);
        for (var s = 0; s < p; s++) {
          expect(b.isOut(s), isFalse);
        }
      }
      // Two players keep 4x4.
      final two = start(2);
      expect(two.size, 4);
      expect(two.lineCount, 40);
      expect(two.play({'line': 40}), isNull);
    });

    test('5x5 numbering mirrors 4x4: horizontals 0..29, verticals 30..59', () {
      // (top, bottom, left, right)
      expect(DotsAndBoxesBoard.boxLines(0, 5), (0, 5, 30, 31));
      expect(DotsAndBoxesBoard.boxLines(4, 5), (4, 9, 34, 35));
      expect(DotsAndBoxesBoard.boxLines(6, 5), (6, 11, 37, 38));
      expect(DotsAndBoxesBoard.boxLines(24, 5), (24, 29, 58, 59));
      expect(DotsAndBoxesBoard.boxesOf(0, 5), [0]);
      expect(DotsAndBoxesBoard.boxesOf(29, 5), [24]);
      expect(DotsAndBoxesBoard.boxesOf(31, 5), [0, 1]);
      expect(DotsAndBoxesBoard.boxesOf(59, 5), [24]);
      final b = start(3);
      expect(b.play({'line': 60}), isNull);
      expect(b.play({'line': -1}), isNull);
      expect(play(b, 59).drawn(59), isTrue);
    });

    test('turns pass up the seats and wrap', () {
      var b = start(4);
      final seen = <int>[];
      for (final l in [0, 10, 20, 40, 50, 1]) {
        seen.add(b.seat);
        b = play(b, l);
      }
      expect(seen, [0, 1, 2, 3, 0, 1]);
      expect(b.seat, 2);
      expect(b.drawer(40), 3);
    });

    test('closing a box claims it and the mover goes again', () {
      var b = start(3);
      b = play(b, 0); // seat 0
      b = play(b, 5); // seat 1
      b = play(b, 30); // seat 2
      expect(b.seat, 0);
      b = play(b, 31); // seat 0 closes box 0
      expect(b.owner(0), 0);
      expect(b.seatScores, [1, 0, 0]);
      expect(b.seat, 0);
      b = play(b, 20);
      expect(b.seat, 1);
    });

    test('resign: the seat is skipped, keeps its boxes but cannot win', () {
      var b = DotsAndBoxesBoard.seated(
        players: 3,
        lines: {0, 5, 30, 31},
        owners: {0: 1},
      );
      expect(b.seat, 0);
      // Seat 1 resigns while seat 0 is to move: the turn stays.
      b = resign(b, 1);
      expect(b.isOut(1), isTrue);
      expect(b.seat, 0);
      expect(b.outcome, isNull);
      expect(b.seatScores, [0, 1, 0]);
      // Resigning again changes nothing.
      expect(identical(b.resign(1), b), isTrue);
      // Seat 1 is skipped.
      b = play(b, 20);
      expect(b.seat, 2);
      b = play(b, 21);
      expect(b.seat, 0);
    });

    test('resigning on your turn passes it on', () {
      var b = start(4);
      b = play(b, 0); // seat 1 to move
      b = resign(b, 1);
      expect(b.seat, 2);
      b = resign(b, 3);
      b = play(b, 1); // seat 2
      expect(b.seat, 0);
      b = play(b, 2);
      expect(b.seat, 2);
    });

    test('one seat left wins (resigned), and nothing more plays', () {
      var b = play(start(3), 0);
      b = resign(b, 0);
      expect(b.outcome, isNull);
      b = resign(b, 1);
      expect(b.outcome, const Outcome.seats([2], 'resigned'));
      expect(b.play({'line': 1}), isNull);
      expect(identical(b.resign(2), b), isTrue);
    });

    test('a full board: most boxes among seats still in wins (boxes)', () {
      // Box 24 is left; line 59 closes it.
      Map<int, int> owners(List<int> perSeat) {
        final m = <int, int>{};
        var box = 0;
        for (var s = 0; s < perSeat.length; s++) {
          for (var k = 0; k < perSeat[s]; k++) {
            m[box++] = s;
          }
        }
        return m;
      }

      final pre = DotsAndBoxesBoard.seated(
        players: 3,
        lines: allBut(59),
        owners: owners([8, 9, 7]),
        seat: 2,
      );
      expect(pre.outcome, isNull);
      final win = play(pre, 59);
      expect(win.seatScores, [8, 9, 8]);
      expect(win.outcome, const Outcome.seats([1], 'boxes'));

      // Ties all win.
      final tie = play(
        DotsAndBoxesBoard.seated(
          players: 4,
          lines: allBut(59),
          owners: owners([6, 7, 6, 5]),
          seat: 0,
        ),
        59,
      );
      expect(tie.seatScores, [7, 7, 6, 5]);
      expect(tie.outcome, const Outcome.seats([0, 1], 'boxes'));
      expect(tie.play({'line': 0}), isNull);

      // A resigned seat with the most boxes can't win.
      final out = play(
        DotsAndBoxesBoard.seated(
          players: 3,
          lines: allBut(59),
          owners: owners([5, 12, 7]),
          seat: 0,
          out: {1},
        ),
        59,
      );
      expect(out.seatScores, [6, 12, 7]);
      expect(out.outcome, const Outcome.seats([2], 'boxes'));
    });

    test('replay is deterministic', () {
      final moves = [0, 5, 30, 31, 1, 6, 32, 59, 29];
      var a = start(5), b = start(5);
      for (final l in moves) {
        a = play(a, l);
        b = play(b, l);
      }
      a = resign(a, 3);
      b = resign(b, 3);
      expect(a.seat, b.seat);
      expect(a.seatScores, b.seatScores);
      for (var i = 0; i < a.boxCount; i++) {
        expect(a.owner(i), b.owner(i));
      }
    });
  });

  group('messages in a group chat', () {
    const family = ['M', 'D', 'S'];
    const t = GameType.dotsandboxes;
    MoveBody mv(int ply, Map<String, Object?> a) => MoveBody('g', t, ply, a);

    test('three play, one resigns, the others finish', () {
      final rows = [
        row('M', const GameBody(t, 'M', players: family), id: 'g'),
        row('M', mv(0, {'type': 'play', 'line': 0})),
        // Out of turn: Sam is third.
        row('S', mv(1, {'type': 'play', 'line': 1})),
        row('D', mv(1, {'type': 'play', 'line': 5})),
        row('S', mv(2, {'type': 'play', 'line': 30})),
        // Mom closes box 0 and goes again.
        row('M', mv(3, {'type': 'play', 'line': 31})),
        row('M', mv(4, {'type': 'play', 'line': 40})),
        // Dad resigns on his turn; it passes to Sam.
        row('D', mv(5, {'type': 'resign'})),
        // Dad is out and can't play.
        row('D', mv(5, {'type': 'play', 'line': 41})),
        // Draw offers are ignored with three.
        row('S', mv(5, {'type': 'draw_offer'})),
        row('S', mv(5, {'type': 'play', 'line': 41})),
      ];
      var g = deriveGames(rows, family, direct: false).single;
      expect(g.inert, isFalse);
      expect(g.multi, isTrue);
      expect(g.ply, 6);
      expect(g.drawOfferedBy, isNull);
      expect(g.toMoveUserId, 'M');
      final b = g.board as DotsAndBoxesBoard;
      expect(b.players, 3);
      expect(b.isOut(1), isTrue);
      expect(b.owner(0), 0);
      expect(b.seatScores, [1, 0, 0]);
      expect(b.drawer(41), 2);
      expect(g.over, isFalse);

      // Mom resigns too: Sam is the last one in and wins.
      g = deriveGames([
        ...rows,
        row('M', mv(6, {'type': 'resign'})),
      ], family, direct: false).single;
      expect(g.over, isTrue);
      expect(g.outcome, const Outcome.seats([2], 'resigned'));
      expect(g.winnerUserIds, ['S']);
    });
  });

  group('view, 3+ players', () {
    late List<Map<String, Object?>> played;
    setUp(() => played = []);

    Future<void> pump(
      WidgetTester tester,
      Board b, {
      int? mySeat = 0,
      List<String>? names,
      List<String>? initials,
      double width = 360,
      double height = 640,
    }) async {
      tester.view.physicalSize = Size(width, height);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(Brightness.light),
          home: Scaffold(
            body: BoardView(
              board: b,
              mySeat: mySeat,
              onPlay: played.add,
              names: names,
              initials: initials,
            ),
          ),
        ),
      );
    }

    const names6 = ['You', 'Dad', 'Sam', 'Grandma', 'Grandpa', 'Auntie'];
    const initials6 = ['M', 'D', 'S', 'G', 'P', 'A'];

    testWidgets('six players fit a 360-wide phone with names and initials', (
      tester,
    ) async {
      var b = DotsAndBoxesBoard.seated(
        players: 6,
        lines: {0, 5, 30, 31, 4, 9, 34, 35},
        owners: {0: 2, 4: 5},
        seat: 3,
        out: {4},
      );
      await pump(tester, b, names: names6, initials: initials6);
      expect(tester.takeException(), isNull);
      expect(find.text('S'), findsOneWidget);
      expect(find.text('A'), findsOneWidget);
      for (var i = 0; i < 6; i++) {
        expect(find.byKey(Key('seat-$i')), findsOneWidget);
      }
      expect(find.text('Grandma'), findsOneWidget);
      // Not my turn: taps do nothing.
      await tester.tap(find.byKey(const Key('line-59')), warnIfMissed: false);
      expect(played, isEmpty);
      // My turn (seat 3): a tap plays.
      await pump(tester, b, mySeat: 3, names: names6, initials: initials6);
      await tester.tap(find.byKey(const Key('line-59')));
      expect(played, [
        {'line': 59},
      ]);
      // Desktop panel size too.
      b = play(b, 59);
      await pump(tester, b, names: names6, width: 560, height: 760);
      expect(tester.takeException(), isNull);
    });

    testWidgets('seat row says who is to move and who is out', (tester) async {
      final semantics = tester.ensureSemantics();
      final b = DotsAndBoxesBoard.seated(
        players: 3,
        lines: {0, 5, 30, 31},
        owners: {0: 1},
        seat: 2,
        out: {0},
      );
      await pump(tester, b, mySeat: 1, names: const ['Mom', 'You', 'Sam']);
      expect(tester.takeException(), isNull);
      expect(find.bySemanticsLabel('Mom: 0 boxes, red, out'), findsOneWidget);
      expect(find.bySemanticsLabel('You: 1 box, blue'), findsOneWidget);
      expect(
        find.bySemanticsLabel('Sam: 0 boxes, green, to move'),
        findsOneWidget,
      );
      expect(
        find.bySemanticsLabel('right edge of box 25, not drawn'),
        findsOneWidget,
      );
      semantics.dispose();
    });

    testWidgets('spectators and no names still render', (tester) async {
      await pump(tester, start(4), mySeat: null);
      expect(tester.takeException(), isNull);
      expect(find.text('Red'), findsOneWidget);
      expect(find.text('Amber'), findsOneWidget);
      await tester.tap(find.byKey(const Key('line-0')), warnIfMissed: false);
      expect(played, isEmpty);
    });
  });
}
