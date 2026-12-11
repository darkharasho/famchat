import 'package:flutter/foundation.dart';

import 'rules.dart';

/// Dots and Boxes for 2 to 6 players. Two players play on 4x4 boxes (5x5
/// dots, 40 lines); three or more on 5x5 boxes (6x6 dots, 60 lines). With
/// [size] boxes per side, horizontal lines are `0..size*(size+1)-1` =
/// `row * size + col` (dot rows 0..size top to bottom, cols 0..size-1);
/// vertical lines follow them: `size*(size+1) + row * (size+1) + col` (box rows
/// 0..size-1, dot cols 0..size). Boxes are `row * size + col`. Move:
/// `{"line": n}`; completing a box claims it and the mover goes again,
/// otherwise the turn passes to the next seat still in. Once every line is
/// drawn, most boxes among the seats still in wins (ties all win).
class DotsAndBoxesBoard implements SeatedBoard {
  DotsAndBoxesBoard._(
    this.players,
    List<bool> lines,
    List<int?> drawers,
    List<int?> owners,
    this.lastLine,
    this._seat,
    Set<int> out,
    this._ended,
  ) : _lines = List.unmodifiable(lines),
      _drawers = List.unmodifiable(drawers),
      _owners = List.unmodifiable(owners),
      _out = Set.unmodifiable(out);

  /// A fresh board for [players] seats (2 to 6), seat 0 to move.
  factory DotsAndBoxesBoard.initial([int players = 2]) {
    final n = sizeFor(players);
    return DotsAndBoxesBoard._(
      players,
      List.filled(2 * n * (n + 1), false),
      List.filled(2 * n * (n + 1), null),
      List.filled(n * n, null),
      null,
      0,
      const {},
      null,
    );
  }

  /// A two-player position with [lines] drawn (drawer unknown), [owners] by
  /// box, and [toMove] due.
  @visibleForTesting
  factory DotsAndBoxesBoard.custom(
    Set<int> lines,
    Map<int, Side> owners,
    Side toMove,
  ) => DotsAndBoxesBoard.seated(
    lines: lines,
    owners: owners.map((b, s) => MapEntry(b, s.index)),
    seat: toMove.index,
  );

  /// A position for [players] seats with [lines] drawn (drawer unknown),
  /// [owners] (box to seat), [seat] due and the seats in [out] out.
  @visibleForTesting
  factory DotsAndBoxesBoard.seated({
    int players = 2,
    Set<int> lines = const {},
    Map<int, int> owners = const {},
    int seat = 0,
    Set<int> out = const {},
  }) {
    final n = sizeFor(players);
    final l = List.filled(2 * n * (n + 1), false);
    for (final i in lines) {
      l[i] = true;
    }
    final o = List<int?>.filled(n * n, null);
    owners.forEach((i, s) => o[i] = s);
    return DotsAndBoxesBoard._(
      players,
      l,
      List.filled(l.length, null),
      o,
      null,
      seat,
      out,
      null,
    );
  }

  /// Boxes per side for [players]: 4 for two, 5 for more.
  static int sizeFor(int players) => players > 2 ? 5 : 4;

  @override
  final int players;

  final List<bool> _lines;
  final List<int?> _drawers, _owners;
  final int _seat;
  final Set<int> _out;

  /// Set once the game ends early (everyone but one resigned).
  final Outcome? _ended;

  /// The last line drawn, or null on a fresh board.
  final int? lastLine;

  /// Boxes per side.
  int get size => sizeFor(players);
  int get boxCount => size * size;
  int get horizontalCount => (size + 1) * size;
  int get lineCount => 2 * horizontalCount;

  /// Whether [line] is drawn.
  bool drawn(int line) => _lines[line];

  /// The seat that drew [line], or null if undrawn or unknown.
  int? drawer(int line) => _drawers[line];

  /// The seat owning [box] (`row * size + col`), or null if unclaimed.
  int? owner(int box) => _owners[box];

  /// The lines around [box] on a board [size] boxes wide, as (top, bottom,
  /// left, right).
  static (int, int, int, int) boxLines(int box, [int size = 4]) {
    final h = (size + 1) * size;
    final r = box ~/ size, c = box % size;
    final left = h + r * (size + 1) + c;
    return (r * size + c, (r + 1) * size + c, left, left + 1);
  }

  /// The boxes (one or two) that [line] borders on a board [size] boxes wide.
  static List<int> boxesOf(int line, [int size = 4]) {
    final h = (size + 1) * size;
    if (line < h) {
      final r = line ~/ size, c = line % size;
      return [if (r > 0) (r - 1) * size + c, if (r < size) r * size + c];
    }
    final v = line - h;
    final r = v ~/ (size + 1), c = v % (size + 1);
    return [if (c > 0) r * size + c - 1, if (c < size) r * size + c];
  }

  /// Boxes claimed per seat, in seat order.
  List<int> get seatScores {
    final s = List.filled(players, 0);
    for (final o in _owners) {
      if (o != null) s[o]++;
    }
    return s;
  }

  /// Boxes claimed as (first, second).
  (int, int) get scores {
    final s = seatScores;
    return (s[0], s[1]);
  }

  bool get _full => !_lines.contains(false);

  @override
  int get seat => _seat;

  @override
  bool isOut(int seat) => _out.contains(seat);

  @override
  Outcome? get outcome {
    if (_ended != null) return _ended;
    if (!_full) return null;
    if (players == 2) {
      final (a, b) = scores;
      return Outcome(
        a == b ? null : (a > b ? Side.first : Side.second),
        'boxes',
      );
    }
    final s = seatScores;
    final inSeats = [
      for (var i = 0; i < players; i++)
        if (!_out.contains(i)) i,
    ];
    final best = inSeats.map((i) => s[i]).fold(0, (a, b) => a > b ? a : b);
    return Outcome.seats([
      for (final i in inSeats)
        if (s[i] == best) i,
    ], 'boxes');
  }

  @override
  bool get drawOffers => false;

  /// The next seat after [from] that is still in.
  int _next(int from, Set<int> out) {
    for (var k = 1; k <= players; k++) {
      final s = (from + k) % players;
      if (!out.contains(s)) return s;
    }
    return from;
  }

  @override
  SeatedBoard resign(int seat) {
    if (seat < 0 || seat >= players || _out.contains(seat)) return this;
    if (outcome != null) return this;
    final out = {..._out, seat};
    final left = [
      for (var i = 0; i < players; i++)
        if (!out.contains(i)) i,
    ];
    return DotsAndBoxesBoard._(
      players,
      _lines,
      _drawers,
      _owners,
      lastLine,
      seat == _seat ? _next(_seat, out) : _seat,
      out,
      left.length == 1 ? Outcome.seats(left, 'resigned') : null,
    );
  }

  @override
  Board? play(Map<String, Object?> move) {
    final line = wireInt(move['line']);
    if (line == null || line < 0 || line >= lineCount) return null;
    if (_lines[line] || outcome != null) return null;
    final lines = List.of(_lines)..[line] = true;
    final drawers = List.of(_drawers)..[line] = _seat;
    final owners = List.of(_owners);
    var claimed = false;
    for (final box in boxesOf(line, size)) {
      final (t, b, l, r) = boxLines(box, size);
      if (lines[t] && lines[b] && lines[l] && lines[r]) {
        owners[box] = _seat;
        claimed = true;
      }
    }
    return DotsAndBoxesBoard._(
      players,
      lines,
      drawers,
      owners,
      line,
      claimed ? _seat : _next(_seat, _out),
      _out,
      null,
    );
  }
}
