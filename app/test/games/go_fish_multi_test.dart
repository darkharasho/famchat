import 'dart:convert';

import 'package:famchat/chat/db/chat_db.dart';
import 'package:famchat/chat/plaintext.dart';
import 'package:famchat/games/game_state.dart';
import 'package:famchat/games/go_fish.dart';
import 'package:famchat/games/rng.dart';
import 'package:famchat/games/rules.dart';
import 'package:famchat/games/widgets/board_view.dart';
import 'package:famchat/games/widgets/go_fish_view.dart';
import 'package:famchat/theme/app_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// The card of [rank] (1..13) and [suit] (0..3).
int c(int rank, int suit) => (rank - 1) * 4 + suit;

GoFishBoard ask(GoFishBoard b, int rank, int from) =>
    b.play({'rank': rank, 'from': from})! as GoFishBoard;

const mom = 0, dad = 1, sam = 2, gran = 3;

void main() {
  group('deal', () {
    for (final (n, size) in [(2, 7), (3, 7), (4, 5), (5, 5), (6, 5)]) {
      test(
        '$n players: $size each round-robin from seat 0, the rest is stock',
        () {
          expect(GoFishBoard.handSizeFor(n), size);
          for (var seed = 0; seed < 30; seed++) {
            final deck = shuffled(List.generate(52, (i) => i), Rng(seed));
            final b = GoFishBoard.deal(seed, players: n);
            expect(b.players, n);
            expect(b.stockCount, 52 - n * size);
            for (var s = 0; s < n; s++) {
              final dealt = [for (var i = s; i < n * size; i += n) deck[i]];
              final kept = [
                ...b.handOf(s),
                for (final r in b.booksOf(s)) ...[
                  for (var u = 0; u < 4; u++) c(r, u),
                ],
              ]..sort();
              expect(kept, dealt..sort(), reason: 'seed $seed seat $s');
              expect(b.isOut(s), isFalse);
            }
            expect(b.seat, 0);
            expect(b.outcome, isNull);
          }
        },
      );
    }

    test('two players deal as before', () {
      expect(
        GoFishBoard.deal(5, players: 2).hand(Side.second),
        GoFishBoard.deal(5).hand(Side.second),
      );
      expect(
        (initialBoard(
          GameType.gofish,
          5,
          false,
          false,
          false,
          4,
        ) as GoFishBoard).handOf(3),
        GoFishBoard.deal(5, players: 4).handOf(3),
      );
    });

    test('1 or 7 players is refused', () {
      expect(() => GoFishBoard.deal(1, players: 1), throwsRangeError);
      expect(() => GoFishBoard.deal(1, players: 7), throwsRangeError);
    });
  });

  group('asking', () {
    final three = GoFishBoard.table(
      hands: [
        [c(5, 0), c(7, 0)],
        [c(5, 1), c(9, 0)],
        [c(5, 2), c(5, 3), c(8, 0)],
      ],
      stock: [c(2, 0), c(3, 0)],
    );

    test('an ask must name a player in the game holding cards', () {
      expect(three.play({'rank': 5}), isNull, reason: 'no from');
      expect(three.play({'rank': 5, 'from': mom}), isNull, reason: 'myself');
      expect(
        three.play({'rank': 5, 'from': 3}),
        isNull,
        reason: 'no such seat',
      );
      expect(three.play({'rank': 5, 'from': -1}), isNull);
      expect(three.play({'rank': 5, 'from': '1'}), isNull);
      expect(
        three.play({'rank': 9, 'from': dad}),
        isNull,
        reason: 'a rank I lack',
      );
      expect(three.play({'rank': 5, 'from': 1.0}), isNotNull);
      expect(three.targetsOf(mom), [dad, sam]);
      final outDad = GoFishBoard.table(
        hands: [
          [c(5, 0)],
          [c(5, 1)],
          [c(6, 0)],
        ],
        stock: [c(2, 0)],
        out: {dad},
      );
      expect(outDad.play({'rank': 5, 'from': dad}), isNull);
      expect(outDad.targetsOf(mom), [sam]);
      final empty = GoFishBoard.table(
        hands: [
          [c(5, 0)],
          [],
          [c(6, 0)],
        ],
        stock: [],
      );
      expect(empty.play({'rank': 5, 'from': dad}), isNull);
      expect(empty.targetsOf(mom), [sam]);
    });

    test('two players may not name a player', () {
      final two = GoFishBoard.custom(
        firstHand: [c(5, 0)],
        secondHand: [c(5, 1)],
        stock: [],
      );
      expect(two.play({'rank': 5, 'from': 1}), isNull);
      expect(two.play({'rank': 5, 'from': null}), isNull);
      expect(two.play({'rank': 5}), isNotNull);
    });

    test('only the player asked hands over; a catch goes again', () {
      final b = ask(three, 5, sam);
      expect(b.handOf(mom), [c(5, 0), c(5, 2), c(5, 3), c(7, 0)]);
      expect(b.handOf(sam), [c(8, 0)]);
      expect(b.handOf(dad), [c(5, 1), c(9, 0)], reason: 'Dad was not asked');
      expect(b.seat, mom);
      final e = b.events.single;
      expect(
        (e.asker, e.from, e.rank, e.given, e.again),
        (mom, sam, 5, 2, true),
      );
      // Then Dad's 5 makes Mom a book.
      final booked = ask(b, 5, dad);
      expect(booked.booksOf(mom), [5]);
      expect(booked.events.last.booked, [(mom, 5)]);
      expect(booked.seatScores, [1, 0, 0]);
    });

    test(
      'a miss draws and passes to the next seat; a lucky draw goes again',
      () {
        final miss = ask(three, 7, dad);
        expect(miss.handOf(mom), [c(2, 0), c(5, 0), c(7, 0)]);
        expect(miss.seat, dad);
        expect(miss.events.single.drawn, c(2, 0));
        final lucky = ask(
          GoFishBoard.table(
            hands: [
              [c(7, 0)],
              [c(9, 0)],
              [c(8, 0)],
            ],
            stock: [c(7, 1)],
          ),
          7,
          sam,
        );
        expect(lucky.seat, mom);
        expect(lucky.events.single.again, isTrue);
        // Turns go round: Dad, then Sam, then back to Mom.
        var b = GoFishBoard.table(
          hands: [
            [c(2, 0)],
            [c(3, 0)],
            [c(4, 0)],
          ],
          stock: [c(10, 0), c(11, 0), c(12, 0)],
        );
        final order = <int>[];
        for (var i = 0; i < 4; i++) {
          order.add(b.seat);
          final me = b.seat;
          b = ask(
            b,
            GoFishBoard.rankOf(b.handOf(me).first),
            b.targetsOf(me).first,
          );
        }
        expect(order, [mom, dad, sam, mom]);
      },
    );

    test('the player asked books too and both refill, asker first', () {
      final b = ask(
        GoFishBoard.table(
          hands: [
            [c(5, 0)],
            [c(9, 0)],
            [c(5, 1), c(5, 2), c(5, 3)],
          ],
          stock: [c(2, 0), c(3, 0), c(4, 0)],
        ),
        5,
        sam,
      );
      expect(b.booksOf(mom), [5]);
      expect(b.handOf(mom), [c(2, 0)]);
      expect(b.handOf(sam), [c(3, 0)]);
      expect(b.handOf(dad), [c(9, 0)]);
      expect(b.stockCount, 1);
    });

    test('seats out, or with no cards and no stock, are passed over', () {
      final b = GoFishBoard.table(
        hands: [
          [c(2, 0)],
          [],
          [c(3, 0)],
          [c(4, 0)],
        ],
        stock: [],
        out: {sam},
        turn: dad,
      );
      expect(b.seat, gran);
    });
  });

  group('end', () {
    test('at 13 books the most books win', () {
      final b = ask(
        GoFishBoard.table(
          hands: [
            [c(13, 0)],
            [c(13, 1), c(13, 2), c(13, 3)],
            [],
          ],
          stock: [],
          books: [
            [1, 2, 3],
            [4, 5, 6],
            [7, 8, 9, 10, 11, 12],
          ],
        ),
        13,
        dad,
      );
      expect(b.seatScores, [4, 3, 6]);
      expect(b.outcome, Outcome.seats([sam], 'books'));
    });

    test('a tie: every seat with the most books wins', () {
      final b = ask(
        GoFishBoard.table(
          hands: [
            [c(13, 0)],
            [c(13, 1), c(13, 2), c(13, 3)],
            [],
            [],
          ],
          stock: [],
          books: [
            [1, 2, 3],
            [4, 5, 6, 7],
            [8, 9, 10, 11],
            [12],
          ],
        ),
        13,
        dad,
      );
      expect(b.seatScores, [4, 4, 4, 1]);
      expect(b.outcome?.winners, [mom, dad, sam]);
      expect(b.outcome?.reason, 'books');
      expect(b.play({'rank': 13, 'from': dad}), isNull, reason: 'over');
    });

    test('a resigned player\'s books count but they cannot win', () {
      final b = ask(
        GoFishBoard.table(
          hands: [
            [c(13, 0)],
            [c(13, 1), c(13, 2), c(13, 3)],
            [],
          ],
          stock: [],
          books: [
            [1, 2],
            [3, 4, 5],
            [6, 7, 8, 9, 10, 11, 12],
          ],
          out: {sam},
        ),
        13,
        dad,
      );
      expect(b.outcome, Outcome.seats([mom, dad], 'books'));
    });
  });

  group('resign', () {
    final four = GoFishBoard.table(
      hands: [
        [c(2, 0)],
        [c(9, 2), c(3, 0)],
        [c(4, 0)],
        [c(5, 0)],
      ],
      stock: [c(6, 0)],
      books: [
        [],
        [7],
        [],
        [],
      ],
      turn: dad,
    );

    test('their hand goes to the bottom of the stock, sorted; books stay', () {
      final b = four.resign(dad) as GoFishBoard;
      expect(b.isOut(dad), isTrue);
      expect(b.handOf(dad), isEmpty);
      expect(b.stockCount, 3);
      expect(b.booksOf(dad), [7]);
      expect(b.seatScores, [0, 1, 0, 0]);
      expect(b.outcome, isNull);
      // Turn passes on to Sam, and the deck order is top first, Dad's last.
      expect(b.seat, sam);
      final drew = ask(b, 4, gran);
      expect(drew.events.last.drawn, c(6, 0));
      expect(drew.play({'rank': 5, 'from': dad}), isNull, reason: 'Dad is out');
      expect(drew.targetsOf(gran), [mom, sam]);
    });

    test('not their turn: the turn stays; resigning twice changes nothing', () {
      final b = four.resign(sam) as GoFishBoard;
      expect(b.seat, dad);
      expect(identical(b.resign(sam), b), isTrue);
    });

    test('empty hands draw from the cards put back', () {
      final b = GoFishBoard.table(
        hands: [
          [c(2, 0)],
          [],
          [c(3, 0), c(3, 1)],
        ],
        stock: [],
        turn: mom,
      ).resign(sam) as GoFishBoard;
      expect(b.handOf(dad), [c(3, 0)]);
      expect(b.stockCount, 1);
    });

    test('the last one in wins', () {
      var b = four.resign(mom).resign(dad);
      expect(b.outcome, isNull);
      b = b.resign(gran);
      expect(b.outcome, Outcome.seats([sam], 'resigned'));
      expect(identical(b.resign(sam), b), isTrue);
      expect(b.play({'rank': 4, 'from': gran}), isNull);
    });
  });

  group('log lines with three or more', () {
    const names = ['Mom', 'You', 'Sam'];
    GoFishEvent ev(
      int asker,
      int from, {
      int given = 0,
      int? drawn,
      bool again = false,
      List<(int, int)> booked = const [],
    }) => GoFishEvent(asker, 7, given, drawn, again, booked, from: from);

    test('name whom they asked', () {
      expect(
        goFishLog(ev(mom, sam), dad, names),
        'Mom asked Sam for 7s · Go fish',
      );
      expect(
        goFishLog(ev(mom, dad, given: 2), dad, names),
        'Mom asked you for 7s · you gave 2',
      );
      expect(
        goFishLog(ev(dad, sam, given: 1, again: true), dad, names),
        'You asked Sam for 7s · Sam gave 1',
      );
      expect(
        goFishLog(ev(dad, mom, drawn: c(4, 0)), dad, names),
        'You asked Mom for 7s · Go fish. You drew a 4',
      );
      expect(
        goFishLog(ev(sam, mom, drawn: c(4, 0)), dad, names),
        'Sam asked Mom for 7s · Go fish',
      );
      expect(
        goFishLog(
          ev(sam, mom, given: 1, again: true, booked: [(sam, 7)]),
          dad,
          names,
        ),
        'Sam asked Mom for 7s · Mom gave 1. Sam made a book of 7s',
      );
    });
  });

  group('view', () {
    final theme = buildTheme(Brightness.light);
    const six = ['You', 'Dad', 'Sam', 'Gran', 'Grandpa', 'Aunt'];

    Widget host(Widget child, Size size) => MaterialApp(
      theme: theme,
      home: MediaQuery(
        data: MediaQueryData(size: size),
        child: Scaffold(
          body: Center(
            child: SizedBox(
              width: size.width,
              height: size.height,
              child: child,
            ),
          ),
        ),
      ),
    );

    Future<void> pump(
      WidgetTester tester,
      GoFishBoard board, {
      int? mySeat = 0,
      List<String> names = six,
      Size size = const Size(360, 640),
      void Function(Map<String, Object?>)? onPlay,
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        host(
          BoardView(
            board: board,
            mySeat: mySeat,
            names: names.sublist(0, board.players),
            onPlay: onPlay ?? (_) {},
          ),
          size,
        ),
      );
    }

    testWidgets('six players fit a 360-wide phone, each seat shown', (
      tester,
    ) async {
      final board = GoFishBoard.deal(3, players: 6).resign(4) as GoFishBoard;
      await pump(tester, board);
      expect(tester.takeException(), isNull);
      for (var s = 1; s < 6; s++) {
        expect(find.byKey(Key('ask-$s')), findsOneWidget);
        expect(find.text(six[s]), findsOneWidget);
      }
      expect(find.text('Out'), findsOneWidget);
      for (final c in board.handOf(0)) {
        expect(find.byKey(Key('card-$c')), findsOneWidget);
      }
      for (final c in board.handOf(1)) {
        expect(find.byKey(Key('card-$c')), findsNothing);
      }
      expect(find.text('Tap a player to ask'), findsOneWidget);
    });

    testWidgets('three players on a phone and on a desktop panel', (
      tester,
    ) async {
      final board = GoFishBoard.deal(8, players: 3);
      for (final size in const [
        Size(360, 640),
        Size(360, 480),
        Size(560, 760),
      ]) {
        await pump(tester, board, size: size);
        expect(tester.takeException(), isNull, reason: '$size');
        expect(find.byKey(const Key('ask-1')), findsOneWidget);
        expect(find.byKey(const Key('ask-2')), findsOneWidget);
      }
    });

    testWidgets('pick a player, then a rank, to ask', (tester) async {
      final played = <Map<String, Object?>>[];
      final board = GoFishBoard.deal(3, players: 4);
      await pump(tester, board, onPlay: played.add);
      final rank = GoFishBoard.rankOf(board.handOf(0).first);
      await tester.tap(find.byKey(Key('rank-$rank')));
      expect(played, isEmpty, reason: 'nobody picked yet');
      await tester.tap(find.byKey(const Key('ask-2')));
      await tester.pump();
      expect(find.text('Tap a rank to ask Sam'), findsOneWidget);
      await tester.tap(find.byKey(Key('rank-$rank')));
      expect(played, [
        {'rank': rank, 'from': 2},
      ]);
    });

    testWidgets(
      "on someone else's turn the seats don't pick and it says whose turn",
      (tester) async {
        final played = <Map<String, Object?>>[];
        final board = GoFishBoard.deal(3, players: 4);
        await pump(
          tester,
          board,
          mySeat: 2,
          names: const ['Mom', 'Dad', 'You', 'Gran'],
          onPlay: played.add,
        );
        expect(find.text("Mom's turn"), findsOneWidget);
        await tester.tap(find.byKey(const Key('ask-1')));
        await tester.pump();
        await tester.tap(
          find.byKey(Key('rank-${GoFishBoard.rankOf(board.handOf(2).first)}')),
        );
        expect(played, isEmpty);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('a spectator sees seat 0 at the bottom, no faces', (
      tester,
    ) async {
      final board = GoFishBoard.deal(3, players: 5);
      await pump(
        tester,
        board,
        mySeat: null,
        names: const ['Mom', 'Dad', 'Sam', 'Gran', 'Grandpa'],
      );
      expect(tester.takeException(), isNull);
      for (var s = 1; s < 5; s++) {
        expect(find.byKey(Key('ask-$s')), findsOneWidget);
      }
      expect(find.byKey(const Key('ask-0')), findsNothing);
      for (var s = 0; s < 5; s++) {
        for (final c in board.handOf(s)) {
          expect(find.byKey(Key('card-$c')), findsNothing);
        }
      }
    });

    testWidgets('an ask between two others plays out on a phone', (
      tester,
    ) async {
      final board = GoFishBoard.deal(3, players: 6);
      final rank = GoFishBoard.rankOf(board.handOf(0).first);
      final asked = board.play({'rank': rank, 'from': 3})! as GoFishBoard;
      await pump(
        tester,
        board,
        mySeat: 5,
        names: const ['Mom', 'Dad', 'Sam', 'Gran', 'Grandpa', 'You'],
      );
      await pump(
        tester,
        asked,
        mySeat: 5,
        names: const ['Mom', 'Dad', 'Sam', 'Gran', 'Grandpa', 'You'],
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.textContaining('Gran, got any'), findsOneWidget);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.textContaining('Mom asked Gran for'), findsOneWidget);
    });

    testWidgets('a thumbnail shows every seat\'s books', (tester) async {
      final board = GoFishBoard.table(
        hands: [
          [c(2, 0)],
          [c(3, 0)],
          [c(4, 0)],
        ],
        stock: [],
        books: [
          [5],
          [6, 7],
          [],
        ],
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Center(
            child: SizedBox(
              width: 120,
              height: 80,
              child: BoardView(
                board: board,
                mySeat: 0,
                thumbnail: true,
                onPlay: (_) {},
              ),
            ),
          ),
        ),
      );
      expect(find.text('1–2–0'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('a three-player game through messages', () {
    var n = 0;
    MessageRow row(String sender, Plaintext p, {String? id}) {
      n++;
      return MessageRow(
        id: id ?? 'm$n',
        chatId: 'c',
        seq: n,
        senderUserId: sender,
        senderDeviceId: '$sender-d',
        kind: p.kind,
        body: jsonEncode(p.toJson()),
        targetId: p is MoveBody ? p.target : null,
        envelope: null,
        createdAt: n,
        state: 'sent',
      );
    }

    MessageRow move(String sender, int ply, Map<String, Object?> action) =>
        row(sender, MoveBody('g', GameType.gofish, ply, action));

    const family = ['A', 'B', 'C'];

    test(
      'asks name a player, a resign takes one out, the last one in wins',
      () {
        final start = row(
          'A',
          const GameBody(GameType.gofish, 'A', seed: 11, players: family),
          id: 'g',
        );
        final dealt = GoFishBoard.deal(11, players: 3);
        final rank = GoFishBoard.rankOf(dealt.handOf(0).first);
        final after = dealt.play({'rank': rank, 'from': 2})! as GoFishBoard;
        final rows = [
          start,
          // No `from` with three players: refused.
          move('A', 0, {'type': 'play', 'rank': rank}),
          move('A', 0, {'type': 'play', 'rank': rank, 'from': 2}),
        ];
        var g = deriveGames(rows, family, direct: false).single;
        expect(g.inert, isFalse);
        expect(g.ply, 1);
        final b = g.board as GoFishBoard;
        for (var s = 0; s < 3; s++) {
          expect(b.handOf(s), after.handOf(s));
        }
        expect(g.toMoveUserId, family[after.seat]);

        // B resigns: out, hand back to the pond, turn passes on if it was B's.
        rows.add(move('B', 1, {'type': 'resign'}));
        g = deriveGames(rows, family, direct: false).single;
        final r = g.board as GoFishBoard;
        expect(r.isOut(1), isTrue);
        expect(r.stockCount, after.stockCount + after.handOf(1).length);
        expect(g.over, isFalse);
        expect(g.toMoveUserId, isNot('B'));

        // B can't act any more; then A resigns and C wins.
        rows
          ..add(move('B', 1, {'type': 'play', 'rank': 1, 'from': 0}))
          ..add(move('A', 1, {'type': 'resign'}));
        g = deriveGames(rows, family, direct: false).single;
        expect(g.over, isTrue);
        expect(g.outcome, Outcome.seats([2], 'resigned'));
        expect(g.winnerUserIds, ['C']);

        // The cache replays it the same.
        final cached = GameCache().derive(rows, family, direct: false).single;
        expect(cached.outcome, g.outcome);
      },
    );
  });
}
