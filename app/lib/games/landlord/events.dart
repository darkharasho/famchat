import 'package:flutter/foundation.dart';

import 'cards.dart';

enum LandlordEventKind {
  rolled,
  passedStart,
  bought,
  declined,
  rent,
  tax,
  pot,
  drew,
  paid,
  collected,
  jailed,
  bail,
  usedCard,
  leftJail,
  built,
  sold,
  mortgaged,
  unmortgaged,
  offered,
  accepted,
  rejected,
  interest,
  owes,
  debtPaid,
  bankrupt,
  endTurn,

  /// Left a game of three or more (never in a two-player game).
  resigned,
}

/// One public thing that happened in a Landlord game. [actor] and [other]
/// are seats; [other] is the player paid or paying [actor] (or traded with,
/// or inheriting a bankrupt's estate); null means the bank.
@immutable
class LandlordEvent {
  const LandlordEvent(
    this.actor,
    this.kind, {
    this.space,
    this.amount,
    this.dice,
    this.card,
    this.other,
  });

  final int actor;
  final LandlordEventKind kind;
  final int? space, amount;
  final (int, int)? dice;
  final LandlordCard? card;
  final int? other;
}
