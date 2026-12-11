import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../chat/providers.dart';
import '../../theme/tokens.dart';
import '../game_state.dart';
import '../providers.dart';
import '../rules.dart';
import 'game_bar.dart' show gameGlyph;
import 'game_screen.dart';

/// Asks which game to start in chat [chatId], starts it with me first and
/// opens the board. In a group chat only the games for more than two are
/// offered, and everyone in the group plays. With a game unfinished it offers
/// to open that one.
Future<void> showStartGameSheet(BuildContext context, String chatId) async {
  final choice = await showModalBottomSheet<Object>(
    context: context,
    // Taller than the default 9/16 of the screen when the games need it.
    isScrollControlled: true,
    builder: (context) => StartGameSheet(chatId: chatId),
  );
  if (choice == null || !context.mounted) return;
  if (choice is String) {
    unawaited(openGame(context, chatId, choice));
    return;
  }
  final container = ProviderScope.containerOf(context, listen: false);
  final sync = container.read(chatSyncProvider);
  final me = container.read(myUserIdProvider);
  if (sync == null || me == null || choice is! StartChoice) return;
  final group = container.read(chatProvider(chatId)).value?.kind == 'group';
  final members = container.read(membersProvider(chatId)).value ?? const [];
  final id = await sync.startGame(
    chatId,
    choice.type,
    first: me,
    players: group ? groupSeats(me, [for (final m in members) m.userId]) : null,
    optionalJumps: choice.optionalJumps,
    wholeDeck: choice.wholeDeck,
    twosBeatAces: choice.twosBeatAces,
  );
  if (context.mounted) unawaited(openGame(context, chatId, id));
}

/// A group game's seats: [me] first, then the other [memberIds] in order.
List<String> groupSeats(String me, List<String> memberIds) => [
  me,
  for (final m in memberIds)
    if (m != me) m,
];

/// A game to start, with its house rules.
class StartChoice {
  const StartChoice(
    this.type, {
    this.optionalJumps = false,
    this.wholeDeck = false,
    this.twosBeatAces = false,
  });

  final GameType type;

  /// Checkers: captures may be skipped.
  final bool optionalJumps;

  /// War: play until one player has every card.
  final bool wholeDeck;

  /// War: a 2 beats an ace.
  final bool twosBeatAces;
}

/// The sheet's body: every game, quick ones first, then long ones. Pops with
/// a [StartChoice], or the id of an unfinished game to open. While a game of
/// one kind is unfinished, that kind's games can't start: a line offers to
/// open the running one instead. Checkers carries a chip to make jumps
/// optional (by default a capture, when there is one, must be taken), and War
/// chips to play until someone has the whole deck (by default one pass) and
/// to let a 2 beat an ace (by default aces always win).
class StartGameSheet extends ConsumerStatefulWidget {
  const StartGameSheet({super.key, required this.chatId});

  final String chatId;

  @override
  ConsumerState<StartGameSheet> createState() => _StartGameSheetState();
}

class _StartGameSheetState extends ConsumerState<StartGameSheet> {
  bool _optionalJumps = false;
  bool _wholeDeck = false;
  bool _twosBeatAces = false;

  @override
  Widget build(BuildContext context) {
    final chatId = widget.chatId;
    final theme = Theme.of(context);
    final games = ref.watch(gamesProvider(chatId));
    final group =
        ref.watch(chatProvider(chatId).select((c) => c.value?.kind)) == 'group';
    final seats = ref.watch(
      membersProvider(chatId).select((m) => m.value?.length ?? 0),
    );

    Widget busy(GameState active) => Padding(
      padding: const EdgeInsets.fromLTRB(
        Space.xl,
        Space.sm,
        Space.xl,
        Space.sm,
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              'Finish your current game first',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          const SizedBox(width: Space.md),
          FilledButton(
            onPressed: () => Navigator.pop(context, active.id),
            child: const Text('Open'),
          ),
        ],
      ),
    );

    Widget tile(GameType t, bool enabled) => ListTile(
      enabled: enabled,
      leading: SizedBox.square(
        dimension: 24,
        child: Center(
          child: Text(
            gameGlyph(t),
            style: TextStyle(
              fontSize: 20,
              height: 1,
              fontFamily: t == GameType.tictactoe ? null : 'NotoSansSymbols2',
              color: enabled
                  ? theme.colorScheme.onSurfaceVariant
                  : theme.disabledColor,
            ),
          ),
        ),
      ),
      title: Text(t.title),
      subtitle: group
          ? Text(
              seats > t.maxPlayers
                  ? 'Up to ${t.maxPlayers} players'
                  : t.long
                  ? 'Everyone plays · a long game, played over days'
                  : 'Everyone plays',
            )
          : t.long
          ? const Text('A long game, played over days')
          : t == GameType.war
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${_wholeDeck ? 'Flip cards, higher wins. Play until someone has them all' : 'Flip cards, higher wins. Most cards after one deck'}'
                  '${_twosBeatAces ? '. A 2 beats an ace' : ''}',
                ),
                if (enabled)
                  Padding(
                    padding: const EdgeInsets.only(top: Space.xs),
                    child: Wrap(
                      spacing: Space.sm,
                      runSpacing: Space.xs,
                      children: [
                        FilterChip(
                          key: const Key('whole-deck'),
                          label: const Text('Whole deck'),
                          selected: _wholeDeck,
                          onSelected: (v) => setState(() => _wholeDeck = v),
                        ),
                        FilterChip(
                          key: const Key('twos-beat-aces'),
                          label: const Text('2 beats ace'),
                          selected: _twosBeatAces,
                          onSelected: (v) => setState(() => _twosBeatAces = v),
                        ),
                      ],
                    ),
                  ),
              ],
            )
          : t == GameType.checkers
          ? Text(
              _optionalJumps
                  ? 'Jumps are optional'
                  : 'If you can jump, you have to',
            )
          : null,
      trailing: t == GameType.checkers && enabled
          ? FilterChip(
              key: const Key('optional-jumps'),
              label: const Text('Optional jumps'),
              selected: _optionalJumps,
              onSelected: (v) => setState(() => _optionalJumps = v),
            )
          : null,
      onTap: enabled
          ? () => Navigator.pop(
              context,
              StartChoice(
                t,
                optionalJumps: t == GameType.checkers && _optionalJumps,
                wholeDeck: t == GameType.war && _wholeDeck,
                twosBeatAces: t == GameType.war && _twosBeatAces,
              ),
            )
          : null,
    );

    List<Widget> section(bool long) {
      final active = activeGame(games, long: long);
      return [
        if (active != null) busy(active),
        for (final t in GameType.values)
          if (t.long == long && (!group || t.group))
            tile(t, active == null && (!group || seats <= t.maxPlayers)),
      ];
    }

    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              Space.xl,
              Space.lg,
              Space.xl,
              Space.sm,
            ),
            child: Text('Play a game', style: theme.textTheme.titleMedium),
          ),
          // Scrolls when the games don't fit (short or landscape screens).
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ...section(false),
                  const Divider(),
                  ...section(true),
                ],
              ),
            ),
          ),
          const SizedBox(height: Space.sm),
        ],
      ),
    );
  }
}
