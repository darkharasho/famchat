import 'package:flutter/foundation.dart';

import 'rng.dart';
import 'rules.dart';

/// One ask in Go Fish, for the public log: seat [asker] asked seat [from]
/// for [rank]. [given] is how many cards [from] handed over; [drawn] the card
/// drawn on "Go fish" (null after a match or with an empty stock). The UI
/// must not name [drawn] to anyone but the asker unless it matched ([again]
/// without [given]). [booked] holds the books this play laid, as (holder
/// seat, rank).
@immutable
class GoFishEvent {
  const GoFishEvent(
    this.asker,
    this.rank,
    this.given,
    this.drawn,
    this.again,
    this.booked, {
    required this.from,
  });

  final int asker, from;
  final int rank, given;
  final int? drawn;
  final bool again;
  final List<(int, int)> booked;
}

/// Go Fish for 2 to 6 seats. Cards are `0..51`: rank = `card ~/ 4 + 1` (1 =
/// ace … 13 = king), suit = `card % 4` (♠ ♥ ♦ ♣). Move: `{"rank": 1..13}`, a
/// rank the mover holds; with three or more players also `"from": <seat>`,
/// the player asked (in the game, not the mover, holding cards). A match or a
/// lucky draw goes again, otherwise the turn passes to the next seat. Fours
/// of a kind are booked automatically; a player left with no cards draws one.
/// The game ends at 13 books: most books wins (reason `books`; ties all win
/// with three or more players).
class GoFishBoard implements SeatedBoard {
  GoFishBoard._(
    List<List<int>> hands,
    List<int> stock,
    List<List<int>> books,
    List<bool> out,
    List<GoFishEvent> events,
    this._turn,
  ) : _hands = List.unmodifiable([
        for (final h in hands) List<int>.unmodifiable(h..sort()),
      ]),
      _stock = List.unmodifiable(stock),
      _books = List.unmodifiable([
        for (final b in books) List<int>.unmodifiable(b),
      ]),
      _out = List.unmodifiable(out),
      events = List.unmodifiable(events);

  /// Shuffles `0..51` with [seed], deals [handSizeFor] cards to each of
  /// [players] seats round-robin from seat 0 off the top (index 0), and books
  /// any dealt four of a kind.
  factory GoFishBoard.deal(int seed, {int players = 2}) {
    RangeError.checkValueInInterval(players, 2, maxPlayers, 'players');
    final deck = shuffled(List.generate(52, (i) => i), Rng(seed));
    final dealt = players * handSizeFor(players);
    final hands = [for (var s = 0; s < players; s++) <int>[]];
    for (var i = 0; i < dealt; i++) {
      hands[i % players].add(deck[i]);
    }
    return GoFishBoard._(
      hands,
      deck.sublist(dealt),
      [for (final h in hands) _layBooks(h)],
      List.filled(players, false),
      const [],
      0,
    );
  }

  /// A two-player position as given, with [turn] due (subject to the
  /// empty-hand pass). Lays no books.
  @visibleForTesting
  factory GoFishBoard.custom({
    required List<int> firstHand,
    required List<int> secondHand,
    required List<int> stock,
    List<int> firstBooks = const [],
    List<int> secondBooks = const [],
    Side turn = Side.first,
  }) => GoFishBoard.table(
    hands: [firstHand, secondHand],
    stock: stock,
    books: [firstBooks, secondBooks],
    turn: turn.index,
  );

  /// A position for any number of seats as given ([books] and [out] default
  /// to none), with [turn] due (subject to the pass). Lays no books.
  @visibleForTesting
  factory GoFishBoard.table({
    required List<List<int>> hands,
    required List<int> stock,
    List<List<int>>? books,
    Set<int> out = const {},
    int turn = 0,
  }) => GoFishBoard._(
    [for (final h in hands) List.of(h)],
    List.of(stock),
    [
      for (var s = 0; s < hands.length; s++)
        List.of(books?[s] ?? const <int>[]),
    ],
    [for (var s = 0; s < hands.length; s++) out.contains(s)],
    const [],
    turn,
  );

  /// Cards dealt to each player with two players (see [handSizeFor]).
  static const handSize = 7;
  static const ranks = 13;
  static const maxPlayers = 6;

  /// Cards dealt to each of [players]: 7 with two or three, 5 with more.
  static int handSizeFor(int players) => players <= 3 ? handSize : 5;

  /// How many events [events] keeps.
  static const maxEvents = 200;

  static int rankOf(int card) => card ~/ 4 + 1;
  static int suitOf(int card) => card % 4;

  final List<List<int>> _hands, _books;
  final List<int> _stock;
  final List<bool> _out;

  /// The seat due before the pass (see [seat]).
  final int _turn;

  /// The asks so far, oldest first; at most the last [maxEvents].
  final List<GoFishEvent> events;

  @override
  int get players => _hands.length;

  /// Whether there are more than two seats (asks then name whom they ask).
  bool get multi => players > 2;

  @override
  bool isOut(int seat) => _out[seat];

  /// [seat]'s hand, sorted ascending.
  List<int> handOf(int seat) => _hands[seat];

  /// [seat]'s books, as ranks in the order made.
  List<int> booksOf(int seat) => _books[seat];

  /// [s]'s hand in a two-player game ([handOf] its seat).
  List<int> hand(Side s) => handOf(s.index);

  /// [s]'s books in a two-player game ([booksOf] its seat).
  List<int> books(Side s) => booksOf(s.index);

  int get stockCount => _stock.length;

  /// Books made per seat, in seat order.
  List<int> get seatScores => [for (final b in _books) b.length];

  /// Books made by seats (0, 1): the two players' scores in a two-player game.
  (int, int) get scores => (_books[0].length, _books[1].length);

  bool get _allBooked => _books.fold(0, (n, b) => n + b.length) == ranks;

  /// Whether [s] can take a turn: in the game, holding cards or with a stock
  /// to draw from.
  bool _canAct(int s) =>
      !_out[s] && (_hands[s].isNotEmpty || _stock.isNotEmpty);

  /// The seat to move: the due seat, passing over seats that are out or have
  /// no cards with an empty stock.
  @override
  int get seat {
    final n = players;
    for (var k = 0; k < n; k++) {
      final s = (_turn + k) % n;
      if (_canAct(s)) return s;
    }
    for (var k = 1; k <= n; k++) {
      final s = (_turn + k) % n;
      if (!_out[s]) return s;
    }
    return _turn;
  }

  /// The seat to move as a two-player side.
  Side get toMove => Side.values[seat];

  /// The seats [asker] may ask: everyone else in the game holding cards.
  List<int> targetsOf(int asker) => [
    for (var k = 1; k < players; k++)
      if ((asker + k) % players case final s
          when !_out[s] && _hands[s].isNotEmpty)
        s,
  ];

  @override
  Outcome? get outcome {
    final inGame = [
      for (var s = 0; s < players; s++)
        if (!_out[s]) s,
    ];
    if (inGame.length == 1) return Outcome.seats(inGame, 'resigned');
    if (!_allBooked) return null;
    if (!multi) {
      final (a, b) = scores;
      return Outcome(a > b ? Side.first : Side.second, 'books');
    }
    final best = inGame
        .map((s) => _books[s].length)
        .fold(0, (a, b) => a > b ? a : b);
    return Outcome.seats([
      for (final s in inGame)
        if (_books[s].length == best) s,
    ], 'books');
  }

  @override
  bool get drawOffers => false;

  @override
  Board? play(Map<String, Object?> move) {
    final rank = wireInt(move['rank']);
    if (rank == null || rank < 1 || rank > ranks || outcome != null) {
      return null;
    }
    final me = seat;
    final int them;
    if (multi) {
      final from = wireInt(move['from']);
      if (from == null || !targetsOf(me).contains(from)) return null;
      them = from;
    } else {
      if (move.containsKey('from')) return null;
      them = 1 - me;
    }
    final hands = [for (final h in _hands) List.of(h)];
    final mine = hands[me], theirs = hands[them];
    if (!mine.any((c) => rankOf(c) == rank)) return null;
    final stock = List.of(_stock);

    final given = theirs.where((c) => rankOf(c) == rank).toList();
    int? drawn;
    final bool again;
    if (given.isNotEmpty) {
      theirs.removeWhere((c) => rankOf(c) == rank);
      mine.addAll(given);
      again = true;
    } else if (stock.isNotEmpty) {
      drawn = stock.removeAt(0);
      mine.add(drawn);
      again = rankOf(drawn) == rank;
    } else {
      again = false;
    }

    final books = [for (final b in _books) List.of(b)];
    final booked = <(int, int)>[];
    for (final s in [me, them]) {
      for (final r in _layBooks(hands[s])) {
        books[s].add(r);
        booked.add((s, r));
      }
    }
    for (final h in [mine, theirs]) {
      if (h.isEmpty && stock.isNotEmpty) h.add(stock.removeAt(0));
    }

    final event = GoFishEvent(
      me,
      rank,
      given.length,
      drawn,
      again,
      booked,
      from: them,
    );
    final log = [...events, event];
    return GoFishBoard._(
      hands,
      stock,
      books,
      List.of(_out),
      log.length > maxEvents ? log.sublist(log.length - maxEvents) : log,
      again ? me : (me + 1) % players,
    );
  }

  /// [seat] leaves: their hand goes to the bottom of the stock in order, then
  /// every player left with no cards draws one from the top, in seat order.
  /// Their books still count toward the 13, but they can't win.
  @override
  SeatedBoard resign(int seat) {
    if (seat < 0 || seat >= players || _out[seat] || outcome != null) {
      return this;
    }
    final hands = [for (final h in _hands) List.of(h)];
    final stock = [..._stock, ...hands[seat]];
    hands[seat].clear();
    final out = List.of(_out)..[seat] = true;
    for (var s = 0; s < players; s++) {
      if (!out[s] && hands[s].isEmpty && stock.isNotEmpty) {
        hands[s].add(stock.removeAt(0));
      }
    }
    return GoFishBoard._(
      hands,
      stock,
      [for (final b in _books) List.of(b)],
      out,
      List.of(events),
      _turn,
    );
  }

  /// Removes every four of a kind from [hand]; returns their ranks, lowest
  /// first.
  static List<int> _layBooks(List<int> hand) {
    final counts = List.filled(ranks + 1, 0);
    for (final c in hand) {
      counts[rankOf(c)]++;
    }
    final out = [
      for (var r = 1; r <= ranks; r++)
        if (counts[r] == 4) r,
    ];
    hand.removeWhere((c) => out.contains(rankOf(c)));
    return out;
  }
}
