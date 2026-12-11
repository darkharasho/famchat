import 'package:flutter/foundation.dart';

import '../rng.dart';
import '../rules.dart';
import 'cards.dart';
import 'events.dart';
import 'spaces.dart';

export 'cards.dart';
export 'events.dart';
export 'spaces.dart';

/// What the player who must act now is doing.
enum LandlordPhase { roll, buy, end, trade, debt }

/// The turn player's own stage. [jailMove] is the third failed jail roll
/// waiting for its bail debt to be paid; it is never a visible phase.
enum _Stage { roll, buy, end, jailMove }

/// A pending trade offer from seat [from] to seat [to].
@immutable
class LandlordOffer {
  const LandlordOffer({
    required this.from,
    required this.to,
    this.giveCash = 0,
    this.giveCards = 0,
    this.getCash = 0,
    this.getCards = 0,
    this.giveSpaces = const [],
    this.getSpaces = const [],
  });

  final int from, to;
  final int giveCash, giveCards, getCash, getCards;
  final List<int> giveSpaces, getSpaces;
}

/// Seat [debtor] owes [amount] to seat [creditor] (null: the bank).
@immutable
class LandlordDebt {
  const LandlordDebt(
    this.debtor,
    this.creditor,
    this.amount, {
    this.space,
    this.event,
    this.announced = false,
    this.toPot = false,
  });

  final int debtor;
  final int? creditor;
  final int amount;

  /// The space it's for (rent, tax, interest), if any.
  final int? space;

  /// Logged if it is paid at once (rent, tax, a card…); a debt that waits is
  /// logged as `owes`, then `debtPaid`.
  final LandlordEvent? event;

  /// Whether it couldn't be paid at once (an `owes` event was logged).
  final bool announced;

  /// Whether it goes into the Rest Stop pot (tax, bail, card payments) rather than the bank.
  final bool toPot;

  LandlordDebt _to(int? c) =>
      LandlordDebt(debtor, c, amount, space: space, event: event, announced: announced, toPot: toPot);
}

/// Landlord for 2 to 6 players, a full-rules property-trading game
/// (docs/superpowers/specs/2026-11-18-go-fish-and-landlord-design.md).
/// Moves are `{"a": "<action>", ...}`; [seat] is whoever must act now.
///
/// Players are seats `0..players-1`; turns pass up the seats, skipping
/// players who are out. With two players the game ends at the first
/// bankruptcy; with more a bankrupt player is out (their properties go to
/// the player they owed, or back to the bank) and the last one in wins.
class LandlordBoard implements SeatedBoard {
  LandlordBoard._(_State s)
    : players = s.players,
      _rng = s.rng,
      turnSeat = s.turn,
      _pos = List.unmodifiable(s.pos),
      _cash = List.unmodifiable(s.cash),
      _owner = List.unmodifiable(s.owner),
      _level = List.unmodifiable(s.level),
      _mortgaged = List.unmodifiable(s.mortgaged),
      _inJail = List.unmodifiable(s.inJail),
      _tries = List.unmodifiable(s.tries),
      _held = List.unmodifiable([for (final h in s.held) List<int>.unmodifiable(h)]),
      _out = List.unmodifiable(s.out),
      _luck = List.unmodifiable(s.luck),
      _fund = List.unmodifiable(s.fund),
      pot = s.pot,
      _stage = s.stage,
      _again = s.again,
      _doubles = s.doubles,
      dice = s.dice,
      trade = s.trade,
      debts = List.unmodifiable(s.debts),
      events = List.unmodifiable(s.events),
      _outcome = s.outcome;

  /// A new game for [players] seats (2 to 6): shuffles Luck, then Family
  /// Fund, with [seed]. Everyone starts on Start with [startCash].
  factory LandlordBoard.setup(int seed, {int players = 2}) {
    assert(players >= 2 && players <= 6);
    final r = Rng(seed);
    final luck = shuffled(List.generate(16, (i) => i), r);
    final fund = shuffled(List.generate(16, (i) => i + 16), r);
    return LandlordBoard._(_State.fresh(players, r.state, luck, fund));
  }

  /// A two-player position as given, for tests. Null decks are in their
  /// pre-shuffle order without the [held] cards.
  @visibleForTesting
  factory LandlordBoard.custom({
    int rng = 1,
    Side turn = Side.first,
    (int, int) positions = (0, 0),
    (int, int) cash = (startCash, startCash),
    Map<int, Side> owners = const {},
    Map<int, int> levels = const {},
    Set<int> mortgaged = const {},
    Side? jailed,
    int jailTries = 0,
    (List<int>, List<int>) held = (const [], const []),
    List<int>? luck,
    List<int>? fund,
    int pot = 0,
  }) => LandlordBoard.seated(
    rng: rng,
    turn: turn.index,
    positions: [positions.$1, positions.$2],
    cash: [cash.$1, cash.$2],
    owners: {for (final e in owners.entries) e.key: e.value.index},
    levels: levels,
    mortgaged: mortgaged,
    jailed: jailed?.index,
    jailTries: jailTries,
    held: [held.$1, held.$2],
    luck: luck,
    fund: fund,
    pot: pot,
  );

  /// A position for any number of seats as given, for tests: [players]
  /// defaults to the length of [cash] or [positions], else 2. Seats in [out]
  /// have left the game.
  @visibleForTesting
  factory LandlordBoard.seated({
    int? players,
    int rng = 1,
    int turn = 0,
    List<int>? positions,
    List<int>? cash,
    Map<int, int> owners = const {},
    Map<int, int> levels = const {},
    Set<int> mortgaged = const {},
    int? jailed,
    int jailTries = 0,
    List<List<int>>? held,
    Set<int> out = const {},
    List<int>? luck,
    List<int>? fund,
    int pot = 0,
  }) {
    final n = players ?? cash?.length ?? positions?.length ?? 2;
    final allHeld = {for (final h in held ?? const <List<int>>[]) ...h};
    final s = _State.fresh(
      n,
      rng,
      luck ?? [for (var i = 0; i < 16; i++) if (!allHeld.contains(i)) i],
      fund ?? [for (var i = 16; i < 32; i++) if (!allHeld.contains(i)) i],
    )
      ..turn = turn
      ..pot = pot;
    if (positions != null) s.pos = List.of(positions);
    if (cash != null) s.cash = List.of(cash);
    if (held != null) s.held = [for (final h in held) List.of(h)];
    for (final o in out) {
      s.out[o] = true;
    }
    owners.forEach((k, v) => s.owner[k] = v);
    levels.forEach((k, v) => s.level[k] = v);
    for (final m in mortgaged) {
      s.mortgaged[m] = true;
    }
    if (jailed != null) {
      s.inJail[jailed] = true;
      s.tries[jailed] = jailTries;
    }
    return LandlordBoard._(s);
  }

  static const startCash = 1500, salary = 200, bail = 50, maxEvents = 200;

  /// How many seats the game has (2 to 6).
  @override
  final int players;

  final int _rng;

  /// Whose turn it is (not necessarily [seat]).
  final int turnSeat;
  final List<int> _pos, _cash, _level, _tries;
  final List<int?> _owner;
  final List<bool> _mortgaged, _inJail, _out;
  final List<List<int>> _held;
  final List<int> _luck, _fund;
  final _Stage _stage;
  final bool _again;
  final int _doubles;
  final Outcome? _outcome;

  /// The last roll, or null before the first.
  final (int, int)? dice;
  final LandlordOffer? trade;

  /// Tax, bail and card payments paid so far, waiting on the Rest Stop for whoever lands there next.
  final int pot;

  /// Debts still to pay, oldest first.
  final List<LandlordDebt> debts;

  /// Recent events, oldest first; at most [maxEvents].
  final List<LandlordEvent> events;

  int positionOf(int seat) => _pos[seat];
  int cashOf(int seat) => _cash[seat];

  /// The seat owning [space], or null for the bank.
  int? ownerOf(int space) => _owner[space];
  int level(int space) => _level[space];
  bool isMortgaged(int space) => _mortgaged[space];
  bool inJailOf(int seat) => _inJail[seat];
  List<int> heldCardsOf(int seat) => _held[seat];

  /// Whether [seat] went bankrupt or resigned (only in a game of three or more).
  @override
  bool isOut(int seat) => _out[seat];

  /// The seats still in the game, in seat order.
  List<int> get activeSeats => [
    for (var i = 0; i < players; i++)
      if (!_out[i]) i,
  ];

  /// The turn player's failed jail rolls so far.
  int get jailTries => _tries[turnSeat];

  @visibleForTesting
  List<int> deck(LandlordDeck d) => d == LandlordDeck.luck ? _luck : _fund;

  // Two-player helpers by side (seat 0 is first, 1 second). In a game of
  // three or more they throw for seats past the second.
  int position(Side s) => positionOf(s.index);
  int cash(Side s) => cashOf(s.index);
  bool inJail(Side s) => inJailOf(s.index);
  List<int> heldCards(Side s) => heldCardsOf(s.index);
  int liquidation(Side s) => liquidationOf(s.index);
  Side? owner(int space) => switch (_owner[space]) {
    final o? => Side.values[o],
    null => null,
  };
  Side get turn => Side.values[turnSeat];
  Side get toMove => Side.values[seat];

  LandlordPhase get phase {
    if (debts.isNotEmpty) return LandlordPhase.debt;
    if (trade != null) return LandlordPhase.trade;
    return switch (_stage) {
      _Stage.roll || _Stage.jailMove => LandlordPhase.roll,
      _Stage.buy => LandlordPhase.buy,
      _Stage.end => LandlordPhase.end,
    };
  }

  /// The rent a visitor would pay on [space] now (0 if unowned or
  /// mortgaged). Utilities need [diceTotal].
  int rentFor(int space, {int? diceTotal}) => _state().rentFor(space, diceTotal ?? 0);

  /// [seat]'s cash plus everything they could sell or mortgage.
  int liquidationOf(int seat) => _state().liquidation(seat);

  @override
  int get seat => debts.isNotEmpty ? debts.first.debtor : trade?.to ?? turnSeat;

  @override
  Outcome? get outcome => _outcome;

  @override
  bool get drawOffers => true;

  @override
  Board? play(Map<String, Object?> move) {
    if (_outcome != null) return null;
    final a = move['a'];
    if (a is! String) return null;
    final s = _state();
    if (!s.act(a, move)) return null;
    return s.finish();
  }

  @override
  SeatedBoard resign(int seat) {
    if (_outcome != null || seat < 0 || seat >= players || _out[seat]) return this;
    final s = _state();
    s.log(LandlordEvent(seat, LandlordEventKind.resigned));
    s.leave(seat, null, 'resigned');
    return s.finish();
  }

  _State _state() => _State(
    players: players,
    rng: _rng,
    turn: turnSeat,
    pos: List.of(_pos),
    cash: List.of(_cash),
    owner: List.of(_owner),
    level: List.of(_level),
    mortgaged: List.of(_mortgaged),
    inJail: List.of(_inJail),
    tries: List.of(_tries),
    held: [for (final h in _held) List.of(h)],
    out: List.of(_out),
    luck: List.of(_luck),
    fund: List.of(_fund),
    pot: pot,
    stage: _stage,
    again: _again,
    doubles: _doubles,
    dice: dice,
    trade: trade,
    debts: List.of(debts),
    events: List.of(events),
    outcome: _outcome,
  );
}

/// The mutable working copy one [LandlordBoard.play] edits.
class _State {
  _State({
    required this.players,
    required this.rng,
    required this.turn,
    required this.pos,
    required this.cash,
    required this.owner,
    required this.level,
    required this.mortgaged,
    required this.inJail,
    required this.tries,
    required this.held,
    required this.out,
    required this.luck,
    required this.fund,
    required this.pot,
    required this.stage,
    required this.again,
    required this.doubles,
    required this.dice,
    required this.trade,
    required this.debts,
    required this.events,
    required this.outcome,
  });

  factory _State.fresh(int players, int rng, List<int> luck, List<int> fund) => _State(
    players: players,
    rng: rng,
    turn: 0,
    pos: List.filled(players, 0),
    cash: List.filled(players, LandlordBoard.startCash),
    owner: List.filled(40, null),
    level: List.filled(40, 0),
    mortgaged: List.filled(40, false),
    inJail: List.filled(players, false),
    tries: List.filled(players, 0),
    held: [for (var i = 0; i < players; i++) <int>[]],
    out: List.filled(players, false),
    luck: luck,
    fund: fund,
    pot: 0,
    stage: _Stage.roll,
    again: false,
    doubles: 0,
    dice: null,
    trade: null,
    debts: [],
    events: [],
    outcome: null,
  );

  final int players;
  int rng;
  int turn;
  List<int> pos, cash, level, tries;
  List<int?> owner;
  List<bool> mortgaged, inJail, out;
  List<List<int>> held;
  List<int> luck, fund;
  int pot;
  _Stage stage;
  bool again;
  int doubles;
  (int, int)? dice;
  LandlordOffer? trade;
  List<LandlordDebt> debts;
  List<LandlordEvent> events;
  Outcome? outcome;

  /// More than two players: trades name a partner, cards pay everyone and
  /// a bankrupt player is out while the others play on.
  bool get multi => players > 2;

  int get toMove {
    if (debts.isNotEmpty) return debts.first.debtor;
    final t = trade;
    if (t != null) return t.to;
    return turn;
  }

  /// The seats still in after [s], in turn order (not [s] itself).
  List<int> othersAfter(int s) => [
    for (var k = 1; k < players; k++)
      if (!out[(s + k) % players]) (s + k) % players,
  ];

  bool get _turnActs => debts.isEmpty && trade == null;

  void log(LandlordEvent e) => events.add(e);

  /// Settles debts and trims the log: the board after an action.
  LandlordBoard finish() {
    settle();
    if (events.length > LandlordBoard.maxEvents) {
      events.removeRange(0, events.length - LandlordBoard.maxEvents);
    }
    return LandlordBoard._(this);
  }

  (int, int) _roll() {
    final r = Rng(rng);
    final d = (r.randInt(6) + 1, r.randInt(6) + 1);
    rng = r.state;
    return d;
  }

  // ---- Actions ----

  /// Applies action [a]; false if it is illegal now.
  bool act(String a, Map<String, Object?> m) {
    final me = turn;
    switch (a) {
      case 'roll':
        if (!_turnActs || stage != _Stage.roll) return false;
        _doRoll();
      case 'pay_bail':
        if (!_turnActs || stage != _Stage.roll || !inJail[me]) return false;
        if (cash[me] < LandlordBoard.bail) return false;
        cash[me] -= LandlordBoard.bail;
        pot += LandlordBoard.bail;
        _leaveJail(me);
        log(LandlordEvent(me, LandlordEventKind.bail, amount: LandlordBoard.bail));
      case 'use_card':
        if (!_turnActs || stage != _Stage.roll || !inJail[me]) return false;
        if (held[me].isEmpty) return false;
        final card = held[me].removeAt(0);
        _deckOf(LandlordCard.values[card].deck).add(card);
        _leaveJail(me);
        log(LandlordEvent(me, LandlordEventKind.usedCard, card: LandlordCard.values[card]));
      case 'buy':
        if (!_turnActs || stage != _Stage.buy) return false;
        final sp = pos[me];
        final price = landlordSpaces[sp].price;
        if (cash[me] < price) return false;
        cash[me] -= price;
        owner[sp] = me;
        log(LandlordEvent(me, LandlordEventKind.bought, space: sp, amount: price));
        _continue();
      case 'decline':
        if (!_turnActs || stage != _Stage.buy) return false;
        final sp = pos[me];
        // No auction: the property stays with the bank.
        log(LandlordEvent(me, LandlordEventKind.declined, space: sp));
        _continue();
      case 'end_turn':
        if (!_turnActs || stage != _Stage.end) return false;
        log(LandlordEvent(me, LandlordEventKind.endTurn));
        _passTurn();
      case 'build':
        final sp = _space(m);
        if (sp == null || !_turnActs || !(stage == _Stage.roll || stage == _Stage.end)) return false;
        return _build(me, sp);
      case 'unmortgage':
        final sp = _space(m);
        if (sp == null || !_turnActs || !(stage == _Stage.roll || stage == _Stage.end)) return false;
        if (owner[sp] != me || !mortgaged[sp]) return false;
        final mv = landlordSpaces[sp].mortgageValue;
        final cost = mv + (mv + 9) ~/ 10;
        if (cash[me] < cost) return false;
        cash[me] -= cost;
        mortgaged[sp] = false;
        log(LandlordEvent(me, LandlordEventKind.unmortgaged, space: sp, amount: cost));
      case 'sell':
        final sp = _space(m);
        if (sp == null || trade != null) return false;
        return _sell(toMove, sp);
      case 'mortgage':
        final sp = _space(m);
        if (sp == null || trade != null) return false;
        final who = toMove;
        final space = landlordSpaces[sp];
        if (owner[sp] != who || mortgaged[sp]) return false;
        if (groupSpaces(space.group!).any((g) => level[g] > 0)) return false;
        mortgaged[sp] = true;
        cash[who] += space.mortgageValue;
        log(LandlordEvent(who, LandlordEventKind.mortgaged, space: sp, amount: space.mortgageValue));
      case 'bankrupt':
        if (debts.isEmpty) return false;
        _bankrupt(debts.first.debtor);
      case 'offer':
        if (!_turnActs || !(stage == _Stage.roll || stage == _Stage.end)) return false;
        final o = _parseOffer(me, m);
        if (o == null) return false;
        trade = o;
        log(LandlordEvent(me, LandlordEventKind.offered, other: multi ? o.to : null));
      case 'accept':
        final o = trade;
        if (o == null || debts.isNotEmpty) return false;
        _exchange(o);
      case 'reject':
        final o = trade;
        if (o == null || debts.isNotEmpty) return false;
        trade = null;
        log(LandlordEvent(o.to, LandlordEventKind.rejected, other: multi ? o.from : null));
      default:
        return false;
    }
    return true;
  }

  /// The turn passes to the next seat still in, at the start of its turn.
  void _passTurn() {
    final next = othersAfter(turn);
    if (next.isNotEmpty) turn = next.first;
    stage = _Stage.roll;
    again = false;
    doubles = 0;
  }

  /// A valid offer from [me] in [m], or null. With more than two players
  /// `with` names the seat it is for; with two it must be absent.
  LandlordOffer? _parseOffer(int me, Map<String, Object?> m) {
    final int to;
    if (multi) {
      final w = wireInt(m['with']);
      if (w == null || w < 0 || w >= players || w == me || out[w]) return null;
      to = w;
    } else {
      if (m.containsKey('with')) return null;
      to = 1 - me;
    }

    (int, List<int>, int)? part(Object? v, int giver) {
      if (v == null) return (0, const [], 0);
      if (v is! Map) return null;
      final c = v['cash'] == null ? 0 : wireInt(v['cash']);
      final k = v['cards'] == null ? 0 : wireInt(v['cards']);
      final raw = v['spaces'] ?? const [];
      if (c == null || k == null || c < 0 || k < 0 || raw is! List) return null;
      final spaces = <int>[];
      for (final x in raw) {
        final sp = wireInt(x);
        if (sp == null || sp < 0 || sp >= 40 || spaces.contains(sp)) return null;
        if (owner[sp] != giver) return null;
        final g = landlordSpaces[sp].group!;
        if (groupSpaces(g).any((y) => level[y] > 0)) return null;
        spaces.add(sp);
      }
      if (c > cash[giver] || k > held[giver].length) return null;
      return (c, spaces, k);
    }

    final give = part(m['give'], me), get = part(m['get'], to);
    if (give == null || get == null) return null;
    final empty = give.$1 == 0 && give.$2.isEmpty && give.$3 == 0 && get.$1 == 0 && get.$2.isEmpty && get.$3 == 0;
    if (empty) return null;
    return LandlordOffer(
      from: me,
      to: to,
      giveCash: give.$1,
      giveSpaces: List.unmodifiable(give.$2),
      giveCards: give.$3,
      getCash: get.$1,
      getSpaces: List.unmodifiable(get.$2),
      getCards: get.$3,
    );
  }

  /// Carries out an accepted offer, then charges mortgage interest: the
  /// offerer's first.
  void _exchange(LandlordOffer o) {
    final a = o.from, b = o.to;
    trade = null;
    cash[a] += o.getCash - o.giveCash;
    cash[b] += o.giveCash - o.getCash;
    for (final sp in o.giveSpaces) {
      owner[sp] = b;
    }
    for (final sp in o.getSpaces) {
      owner[sp] = a;
    }
    final aCards = held[a].sublist(0, o.giveCards);
    final bCards = held[b].sublist(0, o.getCards);
    held[a]
      ..removeRange(0, o.giveCards)
      ..addAll(bCards);
    held[b]
      ..removeRange(0, o.getCards)
      ..addAll(aCards);
    log(LandlordEvent(b, LandlordEventKind.accepted, other: a));
    for (final (to, spaces) in [(a, o.getSpaces), (b, o.giveSpaces)]) {
      for (final sp in spaces) {
        if (!mortgaged[sp]) continue;
        final mv = landlordSpaces[sp].mortgageValue;
        _charge(to, null, (mv + 9) ~/ 10, LandlordEventKind.interest, space: sp);
      }
    }
  }

  /// The `space` field, if it is a valid space index.
  static int? _space(Map<String, Object?> m) {
    final v = wireInt(m['space']);
    return v == null || v < 0 || v >= 40 ? null : v;
  }

  bool _build(int me, int sp) {
    final space = landlordSpaces[sp];
    final g = space.group;
    if (g == null || !g.buildable || owner[sp] != me) return false;
    final set = groupSpaces(g);
    if (set.any((x) => owner[x] != me || mortgaged[x])) return false;
    final l = level[sp];
    if (l >= 5 || set.any((x) => level[x] < l)) return false;
    if (cash[me] < space.houseCost) return false;
    cash[me] -= space.houseCost;
    level[sp] = l + 1;
    log(LandlordEvent(me, LandlordEventKind.built, space: sp, amount: space.houseCost));
    return true;
  }

  bool _sell(int who, int sp) {
    final space = landlordSpaces[sp];
    final l = level[sp];
    if (owner[sp] != who || l == 0) return false;
    final half = space.houseCost ~/ 2;
    // A hotel sells back to 4 houses. The bank never runs out of either.
    if (groupSpaces(space.group!).any((x) => level[x] > l)) return false;
    level[sp] = l - 1;
    cash[who] += half;
    log(LandlordEvent(who, LandlordEventKind.sold, space: sp, amount: half));
    return true;
  }

  /// [s]'s cash plus everything they could sell or mortgage.
  int liquidation(int s) {
    var total = cash[s];
    for (var sp = 0; sp < 40; sp++) {
      if (owner[sp] != s) continue;
      final space = landlordSpaces[sp];
      total += level[sp] * (space.houseCost ~/ 2);
      if (!mortgaged[sp]) total += space.mortgageValue;
    }
    return total;
  }

  /// After a landing, buy or decline: roll again on doubles, else end.
  void _continue() => stage = again ? _Stage.roll : _Stage.end;

  void _leaveJail(int s) {
    inJail[s] = false;
    tries[s] = 0;
  }

  void _goToJail(int s) {
    pos[s] = 10;
    inJail[s] = true;
    tries[s] = 0;
    again = false;
    doubles = 0;
    stage = _Stage.end;
    log(LandlordEvent(s, LandlordEventKind.jailed));
  }

  void _doRoll() {
    final me = turn;
    final d = _roll();
    dice = d;
    final isDouble = d.$1 == d.$2;
    final total = d.$1 + d.$2;
    if (inJail[me]) {
      if (isDouble) {
        _leaveJail(me);
        log(LandlordEvent(me, LandlordEventKind.leftJail, dice: d));
        again = false;
        _moveBy(me, total);
        return;
      }
      tries[me]++;
      if (tries[me] < 3) {
        log(LandlordEvent(me, LandlordEventKind.rolled, dice: d, space: 10));
        again = false;
        stage = _Stage.end;
        return;
      }
      // Third failed roll: pay bail (maybe as a debt), then move.
      log(LandlordEvent(me, LandlordEventKind.rolled, dice: d, space: 10));
      _leaveJail(me);
      again = false;
      stage = _Stage.jailMove;
      _charge(me, null, LandlordBoard.bail, LandlordEventKind.bail, toPot: true);
      return;
    }
    if (isDouble) {
      doubles++;
      if (doubles == 3) {
        log(LandlordEvent(me, LandlordEventKind.rolled, dice: d, space: pos[me]));
        _goToJail(me);
        return;
      }
    }
    again = isDouble;
    _moveBy(me, total, rolled: d);
  }

  /// Moves [s] forward [n] spaces, collecting on passing Start, and resolves.
  void _moveBy(int s, int n, {(int, int)? rolled}) {
    final from = pos[s];
    final to = (from + n) % 40;
    if (rolled != null) log(LandlordEvent(s, LandlordEventKind.rolled, dice: rolled, space: to));
    _moveTo(s, to);
  }

  /// Moves [s] clockwise to [to], collecting 200 on passing or landing on
  /// Start, and resolves the space.
  void _moveTo(int s, int to, {int rentFactor = 1, bool utilityRoll = false}) {
    final from = pos[s];
    if (to < from || (to == 0 && from != 0)) {
      cash[s] += LandlordBoard.salary;
      log(LandlordEvent(s, LandlordEventKind.passedStart, amount: LandlordBoard.salary));
    }
    pos[s] = to;
    _resolve(s, rentFactor: rentFactor, utilityRoll: utilityRoll);
  }

  /// Applies the space [s] is on. Sets the next stage before charging, so a
  /// payment is always the last step.
  void _resolve(int s, {int rentFactor = 1, bool utilityRoll = false}) {
    final sp = landlordSpaces[pos[s]];
    switch (sp.kind) {
      case SpaceKind.property || SpaceKind.station || SpaceKind.utility:
        final o = owner[sp.index];
        if (o == null) {
          stage = _Stage.buy;
          return;
        }
        _continue();
        if (o == s || mortgaged[sp.index]) return;
        int rent;
        if (utilityRoll) {
          final d = _roll();
          rent = 10 * (d.$1 + d.$2);
        } else {
          final d = dice;
          rent = rentFor(sp.index, d == null ? 0 : d.$1 + d.$2) * rentFactor;
        }
        _charge(s, o, rent, LandlordEventKind.rent, space: sp.index);
      case SpaceKind.tax:
        _continue();
        _charge(s, null, sp.tax, LandlordEventKind.tax, space: sp.index, toPot: true);
      case SpaceKind.card:
        _continue();
        _drawCard(s, sp.deck!);
      case SpaceKind.goToJail:
        _goToJail(s);
      case SpaceKind.rest:
        _continue();
        if (pot > 0) {
          cash[s] += pot;
          log(LandlordEvent(s, LandlordEventKind.pot, amount: pot, space: sp.index));
          pot = 0;
        }
      case SpaceKind.start || SpaceKind.jail:
        _continue();
    }
  }

  List<int> _deckOf(LandlordDeck d) => d == LandlordDeck.luck ? luck : fund;

  /// Draws the top card of [d] for [s] and applies it.
  void _drawCard(int s, LandlordDeck d) {
    final deck = _deckOf(d);
    final id = deck.removeAt(0);
    final card = LandlordCard.values[id];
    log(LandlordEvent(s, LandlordEventKind.drew, card: card));
    if (card.jailFree) {
      held[s].add(id);
      return;
    }
    deck.add(id);
    _applyCard(s, card);
  }

  void _applyCard(int s, LandlordCard c) {
    void collect(int n) {
      cash[s] += n;
      log(LandlordEvent(s, LandlordEventKind.collected, amount: n));
    }

    void pay(int n) => _charge(s, null, n, LandlordEventKind.paid, toPot: true);

    int next(List<int> targets) {
      final at = pos[s];
      return targets.firstWhere((t) => t > at, orElse: () => targets.first);
    }

    int repairs(int house, int hotel) {
      var total = 0;
      for (var sp = 0; sp < 40; sp++) {
        if (owner[sp] != s) continue;
        final l = level[sp];
        total += l == 5 ? hotel : l * house;
      }
      return total;
    }

    switch (c) {
      case LandlordCard.luckToStart || LandlordCard.fundToStart:
        _moveTo(s, 0);
      case LandlordCard.luckToNettle:
        _moveTo(s, 24);
      case LandlordCard.luckToFern:
        _moveTo(s, 11);
      case LandlordCard.luckToSouthStation:
        _moveTo(s, 5);
      case LandlordCard.luckToVista:
        _moveTo(s, 39);
      case LandlordCard.luckToUtility:
        _moveTo(s, next(groupSpaces(LandlordGroup.utility)), utilityRoll: true);
      case LandlordCard.luckToStationA || LandlordCard.luckToStationB:
        _moveTo(s, next(groupSpaces(LandlordGroup.station)), rentFactor: 2);
      case LandlordCard.luckBack3:
        pos[s] = (pos[s] + 37) % 40;
        _resolve(s);
      case LandlordCard.luckToJail || LandlordCard.fundToJail:
        _goToJail(s);
      case LandlordCard.luckRepairs:
        pay(repairs(25, 100));
      case LandlordCard.fundRepairs:
        pay(repairs(40, 115));
      case LandlordCard.luckPayOther50:
        // Every other player still in, in turn order.
        for (final o in othersAfter(s)) {
          _charge(s, o, 50, LandlordEventKind.paid);
        }
      case LandlordCard.fundFromOther:
        for (final o in othersAfter(s)) {
          _charge(
            o,
            s,
            10,
            null,
            event: LandlordEvent(s, LandlordEventKind.collected, amount: 10, other: o),
          );
        }
      case LandlordCard.luckCollect50 || LandlordCard.fundCollect50:
        collect(50);
      case LandlordCard.luckCollect150:
        collect(150);
      case LandlordCard.fundCollect200:
        collect(200);
      case LandlordCard.fundCollect100a || LandlordCard.fundCollect100b || LandlordCard.fundCollect100c:
        collect(100);
      case LandlordCard.fundCollect20:
        collect(20);
      case LandlordCard.fundCollect25:
        collect(25);
      case LandlordCard.fundCollect10:
        collect(10);
      case LandlordCard.luckPay15:
        pay(15);
      case LandlordCard.fundPay50 || LandlordCard.fundPay50b:
        pay(50);
      case LandlordCard.fundPay100:
        pay(100);
      case LandlordCard.luckJailFree || LandlordCard.fundJailFree:
        break; // Held above.
    }
  }

  int rentFor(int space, int diceTotal) {
    final o = owner[space];
    if (o == null || mortgaged[space]) return 0;
    final sp = landlordSpaces[space];
    final group = groupSpaces(sp.group!);
    final owned = group.where((g) => owner[g] == o).length;
    switch (sp.kind) {
      case SpaceKind.station:
        return 25 << (owned - 1);
      case SpaceKind.utility:
        return (owned == 2 ? 10 : 4) * diceTotal;
      default:
        final l = level[space];
        if (l > 0) return sp.rent[l];
        return owned == group.length ? sp.rent[0] * 2 : sp.rent[0];
    }
  }

  /// [from] owes [amount] to [to] (null: the bank, or the Rest Stop pot if
  /// [toPot]). [settle] pays it at once if it can, logging [event] (default:
  /// [kind] by [from]).
  void _charge(
    int from,
    int? to,
    int amount,
    LandlordEventKind? kind, {
    int? space,
    LandlordEvent? event,
    bool toPot = false,
  }) {
    if (amount <= 0) return;
    debts.add(
      LandlordDebt(
        from,
        to,
        amount,
        space: space,
        event: event ?? LandlordEvent(from, kind!, amount: amount, space: space, other: to),
        toPot: toPot,
      ),
    );
  }

  /// [s] can't pay the debt at the head of the queue. With two players the
  /// other one wins; with more, [s] is out (see [leave]).
  void _bankrupt(int s) {
    final creditor = debts.first.creditor;
    if (!multi) {
      outcome = Outcome(Side.values[1 - s], 'bankrupt');
      log(LandlordEvent(s, LandlordEventKind.bankrupt));
      return;
    }
    log(LandlordEvent(s, LandlordEventKind.bankrupt, other: creditor));
    leave(s, creditor, 'bankrupt');
  }

  /// [s] leaves a game of three or more: their cash, properties (as they
  /// are) and jail-free cards go to seat [heir], or with no heir the cash
  /// goes to the bank, the properties back to it unowned, unmortgaged and
  /// bare, and the cards to the bottom of their decks. Their debts are
  /// forgiven, debts owed to them go to the bank, a trade with them is off,
  /// and on their turn the next player's begins. With one player left, that
  /// player wins with [reason].
  void leave(int s, int? heir, String reason) {
    out[s] = true;
    if (heir != null) {
      cash[heir] += cash[s];
      held[heir].addAll(held[s]);
    } else {
      for (final id in held[s]) {
        _deckOf(LandlordCard.values[id].deck).add(id);
      }
    }
    cash[s] = 0;
    held[s] = [];
    inJail[s] = false;
    tries[s] = 0;
    for (var sp = 0; sp < 40; sp++) {
      if (owner[sp] != s) continue;
      owner[sp] = heir;
      if (heir == null) {
        level[sp] = 0;
        mortgaged[sp] = false;
      }
    }
    debts = [
      for (final d in debts)
        if (d.debtor != s) d.creditor == s ? d._to(null) : d,
    ];
    if (trade case final t? when t.from == s || t.to == s) trade = null;
    final left = [
      for (var i = 0; i < players; i++)
        if (!out[i]) i,
    ];
    if (left.length == 1) {
      outcome = Outcome.seats(left, reason);
      return;
    }
    if (turn == s) _passTurn();
  }

  /// Pays what can be paid, then runs a waiting jail move. A debtor who
  /// can't raise enough even by selling everything goes bankrupt.
  void settle() {
    while (outcome == null) {
      if (debts.isNotEmpty) {
        final d = debts.first;
        if (cash[d.debtor] < d.amount) {
          if (liquidation(d.debtor) < d.amount) {
            _bankrupt(d.debtor);
            // With more than two the others play on: settle what's left.
            continue;
          } else if (!d.announced) {
            debts[0] = LandlordDebt(
              d.debtor,
              d.creditor,
              d.amount,
              space: d.space,
              event: d.event,
              announced: true,
              toPot: d.toPot,
            );
            log(
              LandlordEvent(
                d.debtor,
                LandlordEventKind.owes,
                amount: d.amount,
                space: d.space,
                other: d.creditor,
              ),
            );
          }
          return;
        }
        debts.removeAt(0);
        cash[d.debtor] -= d.amount;
        final c = d.creditor;
        if (c != null) cash[c] += d.amount;
        if (d.toPot) pot += d.amount;
        if (d.announced) {
          log(LandlordEvent(d.debtor, LandlordEventKind.debtPaid, amount: d.amount, other: c));
        } else if (d.event case final e?) {
          log(e);
        }
        continue;
      }
      if (stage == _Stage.jailMove) {
        stage = _Stage.end;
        final d = dice!;
        _moveBy(turn, d.$1 + d.$2);
        continue;
      }
      return;
    }
  }
}
