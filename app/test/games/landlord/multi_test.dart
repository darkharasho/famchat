import 'dart:math';

import 'package:famchat/games/landlord/landlord.dart';
import 'package:famchat/games/rules.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

/// Luck with [c] on top.
List<int> luckTop(LandlordCard c) => [c.index, for (var i = 0; i < 16; i++) if (i != c.index) i];

/// Family Fund with [c] on top.
List<int> fundTop(LandlordCard c) => [c.index, for (var i = 16; i < 32; i++) if (i != c.index) i];

/// Rolls (2, 4) onto Cedar Street, passes on it and ends the turn.
LandlordBoard passTurn(LandlordBoard b) => act(act(act(b, 'roll'), 'decline'), 'end_turn');

void main() {
  group('setup', () {
    test('everyone starts on Start with the same cash; seat 0 rolls first', () {
      for (final n in [3, 4, 6]) {
        final b = LandlordBoard.setup(9, players: n);
        expect(b.players, n);
        expect(b.activeSeats, List.generate(n, (i) => i));
        for (var s = 0; s < n; s++) {
          expect((b.cashOf(s), b.positionOf(s), b.inJailOf(s), b.heldCardsOf(s).isEmpty, b.isOut(s)), (1500, 0, false, true, false));
        }
        expect((b.seat, b.turnSeat, b.phase), (0, 0, LandlordPhase.roll));
        // The decks shuffle as in a two-player game from the same seed.
        for (final d in LandlordDeck.values) {
          expect(b.deck(d), LandlordBoard.setup(9).deck(d));
        }
      }
    });
  });

  group('turns', () {
    test('go round the seats in order', () {
      var b = LandlordBoard.seated(players: 3, rng: rollsSeed([(2, 4), (2, 4), (2, 4), (2, 4)]));
      final turns = <int>[];
      for (var i = 0; i < 4; i++) {
        turns.add(b.seat);
        b = passTurn(b);
      }
      expect(turns, [0, 1, 2, 0]);
      expect(b.seat, 1);
      expect([for (var s = 0; s < 3; s++) b.positionOf(s)], [12, 6, 6]);
    });

    test('skip players who are out', () {
      var b = LandlordBoard.seated(players: 4, out: {1, 2}, rng: rollsSeed([(2, 4), (2, 4)]));
      b = passTurn(b);
      expect(b.seat, 3);
      b = passTurn(b);
      expect(b.seat, 0);
    });

    test('doubles roll again; jail works per player', () {
      var b = act(LandlordBoard.seated(players: 3, turn: 2, rng: rollsSeed([(3, 3), (1, 2)])), 'roll');
      expect((b.positionOf(2), b.phase, b.seat), (6, LandlordPhase.buy, 2));
      b = act(b, 'decline');
      expect((b.phase, b.seat), (LandlordPhase.roll, 2), reason: 'doubles: again');
      b = act(LandlordBoard.seated(players: 3, turn: 1, positions: [0, 25, 0], rng: rollsSeed([(2, 3)])), 'roll');
      expect((b.positionOf(1), b.inJailOf(1), b.inJailOf(0), b.inJailOf(2)), (10, true, false, false));
      b = act(b, 'end_turn');
      expect(b.seat, 2);
    });

    test('rent goes to whoever owns the space', () {
      final b = act(LandlordBoard.seated(players: 4, turn: 3, owners: {6: 2}, rng: rollsSeed([(2, 4)])), 'roll');
      expect([for (var s = 0; s < 4; s++) b.cashOf(s)], [1500, 1500, 1506, 1494]);
      expect((b.events.last.kind, b.events.last.actor, b.events.last.other), (LandlordEventKind.rent, 3, 2));
    });
  });

  group('trades name a partner', () {
    final b = LandlordBoard.seated(players: 3, owners: {1: 0, 6: 1, 8: 2});

    test('offer to seat 2: only they answer', () {
      final o = act(b, 'offer', {'with': 2, 'give': {'spaces': [1]}, 'get': {'spaces': [8], 'cash': 20}});
      expect((o.phase, o.seat, o.trade!.from, o.trade!.to), (LandlordPhase.trade, 2, 0, 2));
      expect((o.events.last.kind, o.events.last.other), (LandlordEventKind.offered, 2));
      final a = act(o, 'accept');
      expect((a.ownerOf(1), a.ownerOf(8), a.ownerOf(6)), (2, 0, 1));
      expect([for (var s = 0; s < 3; s++) a.cashOf(s)], [1520, 1500, 1480]);
      expect((a.seat, a.phase), (0, LandlordPhase.roll));
      final r = act(o, 'reject');
      expect((r.ownerOf(1), r.seat, r.events.last.actor, r.events.last.other), (0, 0, 2, 0));
    });

    test('the partner is checked: named, in, not me, owning what I ask for', () {
      final give = {'cash': 10};
      expect(legal(b, 'offer', {'give': give}), isFalse, reason: 'no partner');
      expect(legal(b, 'offer', {'with': 0, 'give': give}), isFalse, reason: 'myself');
      expect(legal(b, 'offer', {'with': 3, 'give': give}), isFalse, reason: 'no such seat');
      expect(legal(b, 'offer', {'with': 'x', 'give': give}), isFalse);
      expect(legal(LandlordBoard.seated(players: 3, out: {1}), 'offer', {'with': 1, 'give': give}), isFalse, reason: 'out');
      expect(legal(b, 'offer', {'with': 2, 'get': {'spaces': [6]}}), isFalse, reason: 'seat 1 owns it');
      expect(legal(b, 'offer', {'with': 1, 'get': {'spaces': [6]}}), isTrue);
    });

    test('a two-player offer must not name a partner', () {
      final two = LandlordBoard.custom(owners: {1: Side.first});
      expect(legal(two, 'offer', {'give': {'spaces': [1]}}), isTrue);
      expect(legal(two, 'offer', {'with': 1, 'give': {'spaces': [1]}}), isFalse);
    });
  });

  group('cards pay every player still in', () {
    test('pay each player 50', () {
      final b = act(
        LandlordBoard.seated(players: 4, positions: [4, 0, 0, 0], out: {2}, cash: [1500, 1500, 0, 1500], rng: rollsSeed([(1, 2)]), luck: luckTop(LandlordCard.luckPayOther50)),
        'roll',
      );
      expect(b.positionOf(0), 7);
      expect([for (var s = 0; s < 4; s++) b.cashOf(s)], [1400, 1550, 0, 1550]);
      expect([for (final e in b.events) if (e.kind == LandlordEventKind.paid) (e.actor, e.other)], [(0, 1), (0, 3)]);
    });

    test('collect 10 from each player', () {
      final b = act(
        LandlordBoard.seated(players: 3, positions: [14, 0, 0], rng: rollsSeed([(1, 2)]), fund: fundTop(LandlordCard.fundFromOther)),
        'roll',
      );
      expect([for (var s = 0; s < 3; s++) b.cashOf(s)], [1520, 1490, 1490]);
      expect(b.phase, LandlordPhase.end);
    });

    test("a payer who can't pay goes bankrupt to the collector; the rest pay", () {
      final b = act(
        LandlordBoard.seated(players: 4, positions: [14, 0, 0, 0], cash: [1500, 5, 1500, 1500], owners: {39: 1}, mortgaged: {39}, rng: rollsSeed([(1, 2)]), fund: fundTop(LandlordCard.fundFromOther)),
        'roll',
      );
      expect(b.isOut(1), isTrue);
      expect(b.outcome, isNull);
      expect(b.ownerOf(39), 0, reason: 'their estate goes to the player owed');
      expect([for (var s = 0; s < 4; s++) b.cashOf(s)], [1500 + 5 + 10 + 10, 0, 1490, 1490]);
      expect((b.seat, b.phase), (0, LandlordPhase.end));
    });

    test('the card text says each player', () {
      expect(LandlordCard.luckPayOther50.textFor(2), LandlordCard.luckPayOther50.text);
      expect(LandlordCard.luckPayOther50.textFor(3), contains('each player'));
      expect(LandlordCard.fundFromOther.textFor(5), contains('each player'));
    });
  });

  group('bankruptcy', () {
    test('owing a player: they get my properties, buildings and cash; I am out and the turn passes', () {
      final b = act(
        LandlordBoard.seated(
          players: 3,
          positions: [36, 0, 0],
          cash: [50, 1500, 1500],
          owners: {39: 1, 1: 0, 37: 2},
          mortgaged: {1},
          held: [[7], [], []],
          levels: {39: 1},
          rng: rollsSeed([(1, 2)]),
        ),
        'roll',
      );
      expect(b.isOut(0), isTrue);
      expect(b.outcome, isNull);
      expect((b.ownerOf(1), b.isMortgaged(1)), (1, true));
      expect((b.cashOf(0), b.cashOf(1), b.cashOf(2)), (0, 1550, 1500));
      expect(b.heldCardsOf(1), [7]);
      expect((b.seat, b.turnSeat, b.phase), (1, 1, LandlordPhase.roll));
      expect((b.events.last.kind, b.events.last.actor, b.events.last.other), (LandlordEventKind.bankrupt, 0, 1));
      expect(b.activeSeats, [1, 2]);
    });

    test('owing the bank: my properties go back to it, bare and unmortgaged; cards back in the decks', () {
      final b = act(
        LandlordBoard.seated(
          players: 3,
          turn: 1,
          positions: [0, 35, 0],
          cash: [1500, 10, 1500],
          owners: {1: 1, 39: 1, 6: 1, 8: 1, 9: 1},
          levels: {6: 1, 8: 1, 9: 1},
          mortgaged: {39},
          held: [[], [7, 20], []],
          rng: rollsSeed([(1, 2)]),
        ),
        'roll',
      );
      expect(b.positionOf(1), 38);
      // 10 cash + 3 houses (25 each) + mortgages 30 = 115 >= 100: a debt first.
      expect(b.phase, LandlordPhase.debt);
      final out = act(b, 'bankrupt');
      expect(out.isOut(1), isTrue);
      for (final sp in [1, 39, 6, 8, 9]) {
        expect((out.ownerOf(sp), out.level(sp), out.isMortgaged(sp)), (null, 0, false), reason: '$sp');
      }
      expect(out.deck(LandlordDeck.luck).last, 7);
      expect(out.deck(LandlordDeck.fund).last, 20);
      expect((out.cashOf(0), out.cashOf(2), out.pot), (1500, 1500, 0));
      expect((out.seat, out.phase), (2, LandlordPhase.roll));
    });

    test('the last one in wins', () {
      final b = act(
        LandlordBoard.seated(players: 4, positions: [36, 0, 0, 0], cash: [50, 1500, 1500, 1500], owners: {39: 3}, levels: {39: 1}, out: {1, 2}, rng: rollsSeed([(1, 2)])),
        'roll',
      );
      expect(b.outcome, const Outcome.seats([3], 'bankrupt'));
      expect(b.outcome!.winners, [3]);
      expect(b.play({'a': 'roll'}), isNull);
    });

    test('two players: the first bankruptcy ends the game as before', () {
      final b = act(LandlordBoard.custom(rng: rollsSeed([(1, 2)]), positions: (36, 0), cash: (50, 1500), owners: {39: Side.second}, levels: {39: 1}), 'roll');
      expect(b.outcome?.winner, Side.second);
      expect(b.isOut(0), isFalse);
    });
  });

  group('resign', () {
    final b = LandlordBoard.seated(players: 3, owners: {1: 1, 3: 1, 6: 2}, levels: {1: 2, 3: 2}, held: [[], [7], []]);

    test('another player leaves: their properties go to the bank and play goes on', () {
      final r = b.resign(1) as LandlordBoard;
      expect(r.isOut(1), isTrue);
      expect((r.ownerOf(1), r.level(1), r.ownerOf(3), r.ownerOf(6)), (null, 0, null, 2));
      expect(r.deck(LandlordDeck.luck).last, 7);
      expect((r.seat, r.outcome, r.cashOf(1)), (0, null, 0));
      expect((r.events.last.kind, r.events.last.actor), (LandlordEventKind.resigned, 1));
      expect(identical(r.resign(1), r), isTrue, reason: 'out already');
    });

    test('on my turn it passes to the next player', () {
      final rolled = act(LandlordBoard.seated(players: 3, rng: rollsSeed([(3, 3)])), 'roll');
      expect(rolled.phase, LandlordPhase.buy);
      final r = rolled.resign(0) as LandlordBoard;
      expect((r.seat, r.turnSeat, r.phase), (1, 1, LandlordPhase.roll));
    });

    test('a pending trade with them is off; a debt owed to them goes to the bank', () {
      final o = act(b, 'offer', {'with': 1, 'give': {'cash': 10}});
      final r = o.resign(1) as LandlordBoard;
      expect((r.trade, r.phase, r.seat), (null, LandlordPhase.roll, 0));
      final owing = act(LandlordBoard.seated(players: 3, positions: [36, 0, 0], cash: [100, 1500, 1500], owners: {39: 1, 6: 0, 8: 0}, levels: {39: 1}, rng: rollsSeed([(1, 2)])), 'roll');
      expect((owing.phase, owing.debts.single.creditor), (LandlordPhase.debt, 1));
      final r2 = owing.resign(1) as LandlordBoard;
      expect(r2.debts.single.creditor, isNull);
      final paid = act(act(r2, 'mortgage', {'space': 6}), 'mortgage', {'space': 8});
      expect((paid.phase, paid.cashOf(0), paid.cashOf(1)), (LandlordPhase.end, 100 + 50 + 50 - 200, 0));
    });

    test('the last one in wins; resigned if the last exit was a resign', () {
      final r = (b.resign(2) as LandlordBoard).resign(0) as LandlordBoard;
      expect(r.outcome, const Outcome.seats([1], 'resigned'));
      final bankruptThenResign = act(
        LandlordBoard.seated(players: 3, positions: [36, 0, 0], cash: [50, 1500, 1500], owners: {39: 1}, levels: {39: 1}, rng: rollsSeed([(1, 2)])),
        'roll',
      );
      expect(bankruptThenResign.outcome, isNull);
      final end = bankruptThenResign.resign(1) as LandlordBoard;
      expect(end.outcome, const Outcome.seats([2], 'resigned'));
      expect(identical(end.resign(2), end), isTrue, reason: 'over');
    });
  });

  test('random 3 to 6 player games keep their invariants and replay the same', () {
    var ended = 0;
    for (var g = 0; g < 40; g++) {
      final rnd = Random(g);
      final n = 3 + g % 4;
      var b = LandlordBoard.setup(1000 + g, players: n);
      final moves = <Object>[];
      for (var i = 0; i < 1500 && b.outcome == null; i++) {
        final LandlordBoard next;
        if (rnd.nextInt(150) == 0) {
          // Someone (anyone still in) resigns.
          final who = b.activeSeats[rnd.nextInt(b.activeSeats.length)];
          next = b.resign(who) as LandlordBoard;
          moves.add(who);
        } else {
          final a = randomMultiAction(rnd, b);
          if (a == null) break;
          next = b.play(a)! as LandlordBoard;
          moves.add(a);
        }
        b = next;
        if (b.outcome == null) expect(b.isOut(b.seat), isFalse, reason: 'game $g step $i ${moves.last}: the seat to act is in');
        for (var s = 0; s < n; s++) {
          if (!b.isOut(s)) continue;
          expect(b.cashOf(s), 0);
          expect(b.heldCardsOf(s), isEmpty);
          expect([for (var sp = 0; sp < 40; sp++) if (b.ownerOf(sp) == s) sp], isEmpty);
        }
        expect(b.deck(LandlordDeck.luck).length + b.deck(LandlordDeck.fund).length + [for (var s = 0; s < n; s++) ...b.heldCardsOf(s)].length, 32);
      }
      if (b.outcome case final o?) {
        ended++;
        expect(o.winners, b.activeSeats);
        expect(o.winners, hasLength(1));
      }
      // The same moves from the same seed give the same game.
      var r = LandlordBoard.setup(1000 + g, players: n);
      for (final m in moves) {
        r = (m is int ? r.resign(m) : r.play(m as Map<String, Object?>)!) as LandlordBoard;
      }
      expect([for (var s = 0; s < n; s++) (r.cashOf(s), r.positionOf(s), r.isOut(s))], [for (var s = 0; s < n; s++) (b.cashOf(s), b.positionOf(s), b.isOut(s))]);
      expect(r.events.length, b.events.length);
    }
    expect(ended, greaterThan(0));
  });
}

/// A random legal action for whoever must act in a game of three or more,
/// favouring the ones that move the game along. Null if none is legal.
Map<String, Object?>? randomMultiAction(Random rnd, LandlordBoard b) {
  final me = b.seat;
  final owned = [for (var s = 0; s < 40; s++) if (b.ownerOf(s) == me) s];
  final others = [for (final s in b.activeSeats) if (s != me) s];
  final partner = others[rnd.nextInt(others.length)];
  final theirs = [for (var s = 0; s < 40; s++) if (b.ownerOf(s) == partner) s];
  final progress = <Map<String, Object?>>[
    {'a': 'roll'}, {'a': 'buy'}, {'a': 'end_turn'}, {'a': 'accept'},
  ];
  final other = <Map<String, Object?>>[
    {'a': 'decline'}, {'a': 'pay_bail'}, {'a': 'use_card'}, {'a': 'reject'},
    for (final s in owned) ...[
      {'a': 'build', 'space': s}, {'a': 'sell', 'space': s}, {'a': 'build', 'space': s}, {'a': 'unmortgage', 'space': s},
    ],
    if (owned.isNotEmpty && theirs.isNotEmpty)
      {'a': 'offer', 'with': partner, 'give': {'spaces': [owned[rnd.nextInt(owned.length)]]}, 'get': {'spaces': [theirs[rnd.nextInt(theirs.length)]], 'cash': 0}},
    if (owned.isNotEmpty) {'a': 'offer', 'with': partner, 'give': {'spaces': [owned.first]}, 'get': {'cash': 50}},
  ];
  final legalProgress = progress.where((m) => b.play(m) != null).toList();
  final legalOther = other.where((m) => b.play(m) != null).toList();
  // In debt with nothing to sell: mortgage, else give up.
  if (b.phase == LandlordPhase.debt) {
    for (final s in owned) {
      for (final a in ['sell', 'mortgage']) {
        if (b.play({'a': a, 'space': s}) != null) return {'a': a, 'space': s};
      }
    }
    return {'a': 'bankrupt'};
  }
  if (legalProgress.isEmpty && legalOther.isEmpty) return null;
  final pickOther = legalOther.isNotEmpty && (legalProgress.isEmpty || rnd.nextInt(4) == 0);
  final from = pickOther ? legalOther : legalProgress;
  return from[rnd.nextInt(from.length)];
}
