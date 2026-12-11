import 'checkers.dart';
import 'chess_board.dart';
import 'dots_and_boxes.dart';
import 'four_in_a_row.dart';
import 'go_fish.dart';
import 'landlord/landlord.dart';
import 'reversi.dart';
import 'tictactoe.dart';
import 'war.dart';

/// An integer read from decoded JSON: an int, or an integral finite double
/// within ±2^53 (`3.0` → 3); null for anything else. On the web `3.0 is int`
/// but not natively, so every platform must read wire numbers through this to
/// agree on which moves are valid.
int? wireInt(Object? v) {
  if (v is! num || !v.isFinite || v.abs() > 9007199254740991) return null;
  final i = v.toInt();
  return i == v ? i : null;
}

enum Side {
  first,
  second;

  Side get other => this == Side.first ? Side.second : Side.first;
}

enum GameType {
  tictactoe('tictactoe', 'Tic-tac-toe'),
  checkers('checkers', 'Checkers'),
  chess('chess', 'Chess'),
  fourinarow('fourinarow', 'Four in a Row'),
  reversi('reversi', 'Reversi'),
  dotsandboxes('dotsandboxes', 'Dots and Boxes'),
  gofish('gofish', 'Go Fish'),
  war('war', 'War'),
  landlord('landlord', 'Landlord');

  const GameType(this.wire, this.title);

  final String wire, title;

  /// Whether the game needs the `game` message's `seed` (it shuffles or
  /// rolls). Without a valid seed such a game is inert.
  bool get seeded => this == gofish || this == war || this == landlord;

  /// Long games (days) get their own slot: a DM can run one long and one
  /// quick game at once.
  bool get long => this == landlord;

  /// This app's version of the game's rules. Every move carries its sender's,
  /// so a phone with older rules (which would replay the same moves to a
  /// different position) knows to update instead of going out of sync. Bump it
  /// whenever a change makes the same moves play out differently.
  /// Landlord: 2 tax goes into the Rest Stop pot; 3 bail and card payments
  /// too; 4 the bank never runs out of houses or hotels. War: 2 the whole-deck
  /// mode; 3 the twos-beat-aces house rule.
  int get rules => switch (this) {
    landlord => 4,
    war => 3,
    _ => 1,
  };

  /// Most players a game can seat. Games for more than two can be played in
  /// group chats, with everyone in the group at the table.
  int get maxPlayers => switch (this) {
    gofish || dotsandboxes || landlord => 6,
    _ => 2,
  };

  /// Whether the game can be played in a group chat (more than two players).
  bool get group => maxPlayers > 2;

  static GameType? fromWire(String s) {
    for (final t in values) {
      if (t.wire == s) return t;
    }
    return null;
  }
}

/// [winner] null means a draw (or, for a game of more than two, see
/// [winners]). [reason] is one of 'line', 'full', 'no_moves',
/// 'checkmate', 'stalemate', 'discs', 'boxes', 'books', 'cards', 'bankrupt', 'threefold', 'fifty_moves',
/// 'insufficient', 'resigned' or 'agreed'.
class Outcome {
  const Outcome(Side? winner, this.reason) : _side = winner, _seats = null;

  /// An outcome by seat (index in the game's players): [winners] empty is a
  /// draw, more than one a tie between them.
  const Outcome.seats(List<int> winners, this.reason)
    : _seats = winners,
      _side = null;

  final Side? _side;
  final List<int>? _seats;
  final String reason;

  /// The winner as a two-player side: null for a draw or tie, or when the
  /// one winner sits past the second seat (see [winners]).
  Side? get winner {
    final w = winners;
    return w.length == 1 && w.single < 2 ? Side.values[w.single] : null;
  }

  /// The winning seats: one, several for a tie, or none for a draw.
  List<int> get winners =>
      _seats ?? (_side == null ? const [] : [_side.index]);

  @override
  bool operator ==(Object other) =>
      other is Outcome &&
      other.reason == reason &&
      other.winners.length == winners.length &&
      Iterable.generate(winners.length).every((i) => other.winners[i] == winners[i]);

  @override
  int get hashCode => Object.hash(reason, Object.hashAll(winners));
}

/// An immutable game position. Positions on two phones are replayed from
/// messages and must agree, so [play] is pure.
abstract class Board {
  /// The seat (index in the game's players: 0 is first) due to act.
  int get seat;

  /// From the position only (not resign/agreed).
  Outcome? get outcome;

  /// Returns the new position, or null if the move is malformed or illegal.
  /// Never throws and never mutates this board.
  Board? play(Map<String, Object?> move);

  /// Whether players may offer draws (false for tic-tac-toe).
  bool get drawOffers;
}

/// A board for exactly two players: [toMove] is seat 0 ([Side.first]) or 1.
mixin TwoSided implements Board {
  Side get toMove;

  @override
  int get seat => toMove.index;
}

/// A board for two or more players (Go Fish, Dots and Boxes, Landlord).
/// Seats are 0..[players]-1 in the game's `players` order.
abstract interface class SeatedBoard implements Board {
  /// How many seats the game has.
  int get players;

  /// Whether [seat] left the game (resigned, or went bankrupt in Landlord).
  bool isOut(int seat);

  /// The position after [seat] resigns in a game of three or more: the game
  /// goes on without them (their turn passes on), and once one seat is left
  /// it wins with reason `resigned`. Returns this board when [seat] is out
  /// already or the game is over.
  SeatedBoard resign(int seat);
}

/// The starting position of [t]. [seed] is the `game` message's seed, used
/// by [GameType.seeded] games (a missing one deals from 0; such games are
/// inert anyway). [optionalJumps] is checkers' house rule, and [wholeDeck]
/// and [twosBeatAces] War's (each ignored by other games). [players] is how
/// many seats a [GameType.group] game has (2 for every other game).
Board initialBoard(
  GameType t, [
  int? seed,
  bool optionalJumps = false,
  bool wholeDeck = false,
  bool twosBeatAces = false,
  int players = 2,
]) {
  switch (t) {
    case GameType.tictactoe:
      return TicTacToeBoard.initial();
    case GameType.checkers:
      return CheckersBoard.initial(optionalJumps: optionalJumps);
    case GameType.chess:
      return ChessBoard.initial();
    case GameType.fourinarow:
      return FourInARowBoard.initial();
    case GameType.reversi:
      return ReversiBoard.initial();
    case GameType.dotsandboxes:
      return DotsAndBoxesBoard.initial(players);
    case GameType.gofish:
      return GoFishBoard.deal(seed ?? 0, players: players);
    case GameType.war:
      return WarBoard.deal(seed ?? 0, wholeDeck: wholeDeck, twosBeatAces: twosBeatAces);
    case GameType.landlord:
      return LandlordBoard.setup(seed ?? 0, players: players);
  }
}
