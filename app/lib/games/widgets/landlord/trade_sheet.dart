import 'package:material_ui/material_ui.dart';

import '../../landlord/landlord.dart';
import '../board_parts.dart';
import 'landlord_log.dart';

/// Composes a trade offer from seat [me]: spaces, cash and jail-free cards
/// on each side, and with three or more players whom it is for. Send stays
/// off until the board would accept the offer.
Future<void> showTradeSheet(
  BuildContext context,
  LandlordBoard b,
  int me,
  List<String> names,
  void Function(Map<String, Object?> move) onPlay,
) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (context) => SafeArea(
      child: TradeComposer(board: b, me: me, names: names, onPlay: onPlay),
    ),
  );
}

class TradeComposer extends StatefulWidget {
  const TradeComposer({super.key, required this.board, required this.me, required this.names, required this.onPlay});

  final LandlordBoard board;
  final int me;

  /// Display names in seat order.
  final List<String> names;
  final void Function(Map<String, Object?> move) onPlay;

  @override
  State<TradeComposer> createState() => _TradeComposerState();
}

class _TradeComposerState extends State<TradeComposer> {
  final _give = <int>{}, _get = <int>{};
  int _giveCash = 0, _getCash = 0, _giveCards = 0, _getCards = 0;

  /// The players I could trade with: everyone still in, in turn order.
  late final List<int> _partners = [
    for (var k = 1; k < widget.board.players; k++)
      if (!widget.board.isOut((widget.me + k) % widget.board.players)) (widget.me + k) % widget.board.players,
  ];

  /// Whom the offer is for.
  late int _with = _partners.firstOrNull ?? (widget.me + 1) % widget.board.players;

  bool get _multi => widget.board.players > 2;

  Map<String, Object?> get _offer => {
    'a': 'offer',
    if (_multi) 'with': _with,
    'give': {'cash': _giveCash, 'spaces': _give.toList()..sort(), 'cards': _giveCards},
    'get': {'cash': _getCash, 'spaces': _get.toList()..sort(), 'cards': _getCards},
  };

  String _nameOf(int s) => s < widget.names.length ? widget.names[s] : 'Player ${s + 1}';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final b = widget.board;
    final them = _with;
    final other = _nameOf(them);
    final valid = b.play(_offer) != null;

    Widget column(
      String title,
      String prefix,
      int owner,
      Set<int> picked,
      int cash,
      int cards,
      void Function(int) setCash,
      void Function(int) setCards,
    ) {
      final spaces = [
        for (var i = 0; i < 40; i++)
          if (b.ownerOf(i) == owner) i,
      ];
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: theme.textTheme.titleSmall),
          const SizedBox(height: 8),
          if (spaces.isEmpty) Text('No properties', style: theme.textTheme.bodySmall),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final i in spaces)
                FilterChip(
                  key: Key('$prefix-$i'),
                  avatar: CircleAvatar(backgroundColor: landlordSpaces[i].group!.color, radius: 6),
                  label: Text(landlordSpaces[i].name),
                  selected: picked.contains(i),
                  onSelected: (on) => setState(() => on ? picked.add(i) : picked.remove(i)),
                ),
            ],
          ),
          const SizedBox(height: 8),
          TextField(
            key: Key('$prefix-cash'),
            keyboardType: TextInputType.number,
            decoration: InputDecoration(
              labelText: 'Cash',
              prefixText: '\$',
              helperText: 'Up to ${money(b.cashOf(owner))}',
              isDense: true,
            ),
            onChanged: (v) => setState(() => setCash(int.tryParse(v.trim()) ?? 0)),
          ),
          const SizedBox(height: 4),
          if (b.heldCardsOf(owner).isNotEmpty)
            _Stepper(
              key: Key('$prefix-cards'),
              label: 'Jail-free cards $cards',
              onMinus: cards > 0 ? () => setState(() => setCards(cards - 1)) : null,
              onPlus: cards < b.heldCardsOf(owner).length ? () => setState(() => setCards(cards + 1)) : null,
            ),
        ],
      );
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Offer a trade to $other', style: theme.textTheme.titleMedium),
          if (_multi) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final p in _partners)
                  ChoiceChip(
                    key: Key('trade-with-$p'),
                    avatar: CircleAvatar(backgroundColor: seatColor(context, p), radius: 6),
                    label: Text(_nameOf(p)),
                    selected: p == _with,
                    // A new partner: what I'd get starts over.
                    onSelected: (_) => setState(() {
                      _with = p;
                      _get.clear();
                      _getCash = 0;
                      _getCards = 0;
                    }),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 12),
          column(
            'You give',
            'give',
            widget.me,
            _give,
            _giveCash,
            _giveCards,
            (v) => _giveCash = v,
            (v) => _giveCards = v,
          ),
          const Divider(height: 24),
          KeyedSubtree(
            key: ValueKey('get-from-$them'),
            child: column('You get', 'get', them, _get, _getCash, _getCards, (v) => _getCash = v, (v) => _getCards = v),
          ),
          const SizedBox(height: 16),
          FilledButton(
            key: const Key('trade-send'),
            onPressed: valid
                ? () {
                    widget.onPlay(_offer);
                    Navigator.pop(context);
                  }
                : null,
            child: const Text('Send offer'),
          ),
        ],
      ),
    );
  }
}

class _Stepper extends StatelessWidget {
  const _Stepper({super.key, required this.label, this.onMinus, this.onPlus});

  final String label;
  final VoidCallback? onMinus, onPlus;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(child: Text(label)),
      IconButton(onPressed: onMinus, icon: const Icon(Icons.remove), tooltip: 'Less'),
      IconButton(onPressed: onPlus, icon: const Icon(Icons.add), tooltip: 'More'),
    ],
  );
}
