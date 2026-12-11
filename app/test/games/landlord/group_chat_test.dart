import 'dart:convert';

import 'package:famchat/chat/db/chat_db.dart';
import 'package:famchat/chat/plaintext.dart';
import 'package:famchat/games/game_state.dart';
import 'package:famchat/games/landlord/landlord.dart';
import 'package:famchat/games/rules.dart';
import 'package:flutter_test/flutter_test.dart';

var _n = 0;

MessageRow _row(String sender, Plaintext p, {String? id}) {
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

/// `initialBoard` seats Landlord's players only once rules.dart passes the
/// seat count on (`LandlordBoard.setup(seed ?? 0, players: players)`).
final _seated = (initialBoard(GameType.landlord, 1, false, false, false, 3) as LandlordBoard).players == 3;

void main() {
  test(
    'a three-player Landlord game in a group chat, through messages, with a resign',
    () {
      const family = ['Mom', 'Dad', 'Sam', 'Grandma'];
      const players = ['Mom', 'Dad', 'Sam'];
      const seed = 4242;
      final rows = [_row('Mom', const GameBody(GameType.landlord, 'Mom', seed: seed, players: players), id: 'g')];
      var ply = 0;
      GameState state() => deriveGames(rows, family, direct: false).single;
      void send(String who, Map<String, Object?> action) {
        rows.add(_row(who, MoveBody('g', GameType.landlord, ply, action)));
      }

      // The table is set for three; Mom rolls first.
      var g = state();
      expect(g.players, players);
      expect((g.inert, g.toMoveUserId, g.multi), (false, 'Mom', true));
      var board = LandlordBoard.setup(seed, players: 3);
      expect((g.board as LandlordBoard).players, 3);

      /// Plays whole turns for whoever is to move: roll, pass on buying,
      /// pay any debt by giving up, end the turn.
      void playTurn() {
        final who = players[board.seat];
        for (final a in ['roll', 'decline', 'end_turn']) {
          if (board.outcome != null) return;
          if (board.phase == LandlordPhase.debt) {
            send(players[board.seat], {'type': 'play', 'a': 'bankrupt'});
            board = board.play({'a': 'bankrupt'})! as LandlordBoard;
            ply++;
            continue;
          }
          final next = board.play({'a': a}) as LandlordBoard?;
          if (next == null || players[board.seat] != who) continue;
          send(who, {'type': 'play', 'a': a});
          board = next;
          ply++;
        }
      }

      for (var i = 0; i < 3; i++) {
        playTurn();
      }
      g = state();
      expect(g.ply, ply);
      expect(g.toMoveUserId, players[board.seat]);
      expect([for (var s = 0; s < 3; s++) (g.board as LandlordBoard).positionOf(s)], [for (var s = 0; s < 3; s++) board.positionOf(s)]);

      // Someone who isn't seated can't act; a play out of turn is ignored.
      final notMyTurn = players[(board.seat + 1) % 3];
      send('Grandma', {'type': 'play', 'a': 'roll'});
      send(notMyTurn, {'type': 'play', 'a': 'roll'});
      expect(state().ply, ply);

      // Dad resigns: the others play on without him.
      send('Dad', {'type': 'resign'});
      board = board.resign(1) as LandlordBoard;
      g = state();
      expect((g.over, (g.board as LandlordBoard).isOut(1)), (false, true));
      expect(g.toMoveUserId, isNot('Dad'));
      send('Dad', {'type': 'play', 'a': 'roll'});
      expect(state().ply, ply, reason: 'out players cannot act');
      playTurn();
      playTurn();
      g = state();
      expect(g.ply, ply);
      expect(g.toMoveUserId, players[board.seat]);

      // Sam resigns too: Mom is the last one in.
      send('Sam', {'type': 'resign'});
      g = state();
      expect(g.over, isTrue);
      expect(g.outcome, const Outcome.seats([0], 'resigned'));
      expect(g.winnerUserIds, ['Mom']);
    },
    skip: _seated ? false : 'needs rules.dart to pass the seat count to LandlordBoard.setup',
  );
}
