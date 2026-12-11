import 'package:material_ui/material_ui.dart';

import '../dots_and_boxes.dart';
import '../rules.dart';
import 'board_parts.dart';

/// Dots and Boxes: 5x5 dots (6x6 with three or more players) on a flat
/// board. Drawn lines take the drawer's seat colour (red for the first player,
/// blue for the second, then green, amber, purple and teal), claimed boxes are
/// filled with the owner's colour and initial, and the last line is
/// highlighted. Each undrawn line has an invisible diamond-shaped tap target,
/// so a tap anywhere in a box picks its nearest side. Each player's name and
/// score sit above the board (not in thumbnails); with three or more, the
/// seat to move is outlined and seats that resigned are faded. A new line
/// draws itself from dot to dot, and any box it closes pops in after it.
class DotsAndBoxesView extends StatefulWidget {
  const DotsAndBoxesView({
    super.key,
    required this.board,
    required this.mySeat,
    required this.onPlay,
    required this.interactive,
    required this.thumbnail,
    this.initials,
    this.names,
  });

  final DotsAndBoxesBoard board;

  /// My seat, or null for spectators.
  final int? mySeat;
  final void Function(Map<String, Object?> move) onPlay;
  final bool interactive, thumbnail;

  /// Each seat's initial, shown in claimed boxes.
  final List<String>? initials;

  /// Each seat's display name ("You" for the viewer) for the scores, or null.
  final List<String>? names;

  /// A two-player side's colour: its seat's.
  static Color sideColor(BuildContext context, Side side) =>
      seatColor(context, side.index);

  /// The two end dots of [line] on a board [n] boxes wide, as (row, col) in
  /// dot coordinates.
  static ((int, int), (int, int)) _ends(int line, int n) {
    final h = (n + 1) * n;
    if (line < h) {
      final r = line ~/ n, c = line % n;
      return ((r, c), (r, c + 1));
    }
    final v = line - h;
    final r = v ~/ (n + 1), c = v % (n + 1);
    return ((r, c), (r + 1, c));
  }

  /// [line] as a box edge on a board [n] boxes wide, e.g. "top edge of box
  /// 1" (boxes numbered from 1, row by row); an edge shared by two boxes is
  /// named from the lower or right one.
  static String lineName(int line, [int n = 4]) {
    final h = (n + 1) * n;
    if (line < h) {
      final r = line ~/ n, c = line % n;
      return r < n
          ? 'top edge of box ${r * n + c + 1}'
          : 'bottom edge of box ${(r - 1) * n + c + 1}';
    }
    final v = line - h;
    final r = v ~/ (n + 1), c = v % (n + 1);
    return c < n
        ? 'left edge of box ${r * n + c + 1}'
        : 'right edge of box ${r * n + c}';
  }

  @override
  State<DotsAndBoxesView> createState() => _DotsAndBoxesViewState();
}

class _DotsAndBoxesViewState extends MoveMotionState<DotsAndBoxesView> {
  /// The line drawing in and the boxes it closed.
  int? _line;
  Set<int> _boxes = const {};

  @override
  void didUpdateWidget(DotsAndBoxesView old) {
    super.didUpdateWidget(old);
    final a = old.board, b = widget.board, l = b.lastLine;
    if (widget.thumbnail || l == null || a.players != b.players) return;
    if (a.drawn(l) || !b.drawn(l)) return;
    for (var i = 0; i < b.lineCount; i++) {
      if (i != l && a.drawn(i) != b.drawn(i)) return;
    }
    _line = l;
    _boxes = {
      for (var x = 0; x < b.boxCount; x++)
        if (a.owner(x) == null && b.owner(x) != null) x,
    };
    playMove(_boxes.isEmpty ? 320 : 820);
  }

  double get _drawEnd => _boxes.isEmpty ? 1 : 0.36;

  String? _initial(int seat) {
    final i = widget.initials;
    if (i == null || widget.thumbnail || seat >= i.length) return null;
    return i[seat].isEmpty ? null : i[seat];
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: clock,
    builder: (context, _) => _build(context),
  );

  Widget _build(BuildContext context) {
    final board = widget.board, thumbnail = widget.thumbnail;
    final n = board.size;
    final colors = BoardColors.of(context);
    final scheme = Theme.of(context).colorScheme;
    final canPlay =
        widget.interactive &&
        board.outcome == null &&
        board.seat == widget.mySeat &&
        !moving;
    final animating = moving;
    final seatColors = [
      for (var i = 0; i < board.players; i++) seatColor(context, i),
    ];
    final grid = AspectRatio(
      aspectRatio: 1,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(thumbnail ? 6 : 14),
        child: ColoredBox(
          color: colors.light,
          child: LayoutBuilder(
            builder: (context, box) {
              final side = box.biggest.shortestSide;
              final margin = side * (n > 4 ? 0.07 : 0.08);
              final cell = (side - 2 * margin) / n;
              Offset dot(int r, int c) =>
                  Offset(margin + c * cell, margin + r * cell);
              return Stack(
                children: [
                  for (var b = 0; b < board.boxCount; b++)
                    if (board.owner(b) case final owner?)
                      Positioned(
                        left: dot(b ~/ n, b % n).dx,
                        top: dot(b ~/ n, b % n).dy,
                        width: cell,
                        height: cell,
                        child: _pop(b, _box(owner, cell, seatColors[owner])),
                      ),
                  Positioned.fill(
                    child: CustomPaint(
                      painter: _LinesPainter(
                        board: board,
                        dot: dot,
                        cell: cell,
                        seatColors: seatColors,
                        neutral: scheme.onSurface.withValues(alpha: 0.7),
                        guide: colors.target.withValues(
                          alpha: colors.target.a * 0.5,
                        ),
                        highlight: colors.selected,
                        dots: scheme.onSurface,
                        thumbnail: thumbnail,
                        drawing: animating ? _line : null,
                        progress: phase(0, _drawEnd, Curves.easeOutCubic),
                      ),
                    ),
                  ),
                  for (var l = 0; l < board.lineCount; l++)
                    _target(l, dot, cell, canPlay),
                ],
              );
            },
          ),
        ),
      ),
    );
    if (thumbnail) return grid;
    final scores = board.seatScores;
    final names = widget.names;
    final Widget header;
    if (board.players == 2) {
      final seat = widget.mySeat;
      header = ScoreRow(
        mySide: seat == null || seat > 1 ? null : Side.values[seat],
        names: names == null || names.length < 2 ? null : (names[0], names[1]),
        swatch: (side) => DecoratedBox(
          decoration: BoxDecoration(
            color: seatColors[side.index],
            borderRadius: BorderRadius.circular(4),
          ),
        ),
        score: (side) => scores[side.index],
        describe: (side, name) {
          final n = scores[side.index];
          final what =
              '$n ${n == 1 ? 'box' : 'boxes'}, '
              '${seatColourName(side.index)}';
          return name == null ? what : '$name: $what';
        },
      );
    } else {
      header = _SeatRow(
        board: board,
        names: names,
        mySeat: widget.mySeat,
        seatColors: seatColors,
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [header, Flexible(child: grid)],
    );
  }

  /// A box just closed grows in with a small overshoot once its line is
  /// drawn; other boxes sit still.
  Widget _pop(int box, Widget child) {
    if (!moving || !_boxes.contains(box)) return child;
    final t = phase(_drawEnd, 1, Curves.easeOutBack);
    return Opacity(
      opacity: phase(_drawEnd, _drawEnd + 0.15),
      child: Transform.scale(scale: 0.4 + 0.6 * t, child: child),
    );
  }

  Widget _box(int owner, double cell, Color color) {
    final initial = _initial(owner);
    return Padding(
      padding: EdgeInsets.all(cell * 0.06),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.28),
          borderRadius: BorderRadius.circular(widget.thumbnail ? 1 : 6),
        ),
        child: initial == null
            ? null
            : Center(
                child: Text(
                  initial,
                  style: TextStyle(
                    color: color,
                    fontSize: cell * 0.42,
                    fontWeight: FontWeight.w800,
                    height: 1,
                  ),
                ),
              ),
      ),
    );
  }

  /// An invisible diamond around [line]'s midpoint: half of each adjacent box,
  /// so targets tile the board without overlapping.
  Widget _target(
    int line,
    Offset Function(int r, int c) dot,
    double cell,
    bool canPlay,
  ) {
    final board = widget.board;
    final ((r1, c1), (r2, c2)) = DotsAndBoxesView._ends(line, board.size);
    final mid = (dot(r1, c1) + dot(r2, c2)) / 2;
    final playable =
        canPlay && !board.drawn(line) && board.play({'line': line}) != null;
    return Positioned(
      left: mid.dx - cell / 2,
      top: mid.dy - cell / 2,
      width: cell,
      height: cell,
      child: Semantics(
        label:
            '${DotsAndBoxesView.lineName(line, board.size)}, '
            '${board.drawn(line) ? 'drawn' : 'not drawn'}',
        button: playable,
        excludeSemantics: true,
        child: ClipPath(
          clipper: const _Diamond(),
          child: GestureDetector(
            key: Key('line-$line'),
            behavior: HitTestBehavior.opaque,
            onTap: playable ? () => widget.onPlay({'line': line}) : null,
            child: const SizedBox.expand(),
          ),
        ),
      ),
    );
  }
}

/// Every seat of a game for three or more in seat order: colour, name and
/// boxes, wrapping onto more lines when needed. The seat to move is outlined
/// in its colour; seats that resigned are faded and struck through.
class _SeatRow extends StatelessWidget {
  const _SeatRow({
    required this.board,
    required this.names,
    required this.mySeat,
    required this.seatColors,
  });

  final DotsAndBoxesBoard board;
  final List<String>? names;
  final int? mySeat;
  final List<Color> seatColors;

  String _name(int seat) {
    final n = names;
    final s = n != null && seat < n.length ? n[seat].split(' ').first : '';
    if (s.isNotEmpty) return s;
    final c = seatColourName(seat);
    return '${c[0].toUpperCase()}${c.substring(1)}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scores = board.seatScores;
    final live = board.outcome == null;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Wrap(
        alignment: WrapAlignment.center,
        spacing: 6,
        runSpacing: 4,
        children: [
          for (var i = 0; i < board.players; i++)
            _entry(theme, i, scores[i], live && board.seat == i),
        ],
      ),
    );
  }

  Widget _entry(ThemeData theme, int i, int score, bool toMove) {
    final out = board.isOut(i);
    return Opacity(
      opacity: out ? 0.4 : 1,
      child: Semantics(
        label: [
          '${_name(i)}: $score ${score == 1 ? 'box' : 'boxes'}',
          seatColourName(i),
          if (toMove) 'to move',
          if (out) 'out',
        ].join(', '),
        excludeSemantics: true,
        child: DecoratedBox(
          key: Key('seat-$i'),
          decoration: BoxDecoration(
            color: toMove ? seatColors[i].withValues(alpha: 0.14) : null,
            border: Border.all(
              color: toMove ? seatColors[i] : const Color(0x00000000),
              width: 1.5,
            ),
            borderRadius: BorderRadius.circular(999),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox.square(
                  dimension: 12,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: seatColors[i],
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                ),
                const SizedBox(width: 5),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 88),
                  child: Text(
                    _name(i),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: i == mySeat ? FontWeight.w700 : null,
                      decoration: out ? TextDecoration.lineThrough : null,
                    ),
                  ),
                ),
                const SizedBox(width: 5),
                Text(
                  '$score',
                  key: Key('count-seat-$i'),
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Diamond extends CustomClipper<Path> {
  const _Diamond();

  @override
  Path getClip(Size size) => Path()
    ..moveTo(size.width / 2, 0)
    ..lineTo(size.width, size.height / 2)
    ..lineTo(size.width / 2, size.height)
    ..lineTo(0, size.height / 2)
    ..close();

  @override
  bool shouldReclip(_Diamond oldClipper) => false;
}

class _LinesPainter extends CustomPainter {
  _LinesPainter({
    required this.board,
    required this.dot,
    required this.cell,
    required this.seatColors,
    required this.neutral,
    required this.guide,
    required this.highlight,
    required this.dots,
    required this.thumbnail,
    this.drawing,
    this.progress = 1,
  });

  final DotsAndBoxesBoard board;
  final Offset Function(int r, int c) dot;
  final double cell;

  /// Each seat's colour, for the lines it drew.
  final List<Color> seatColors;
  final Color neutral, guide, highlight, dots;
  final bool thumbnail;

  /// The line drawing in, [progress] of the way from its first dot.
  final int? drawing;
  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    final width = cell * (thumbnail ? 0.08 : 0.07);
    Paint stroke(Color c, double w) => Paint()
      ..color = c
      ..strokeWidth = w
      ..strokeCap = StrokeCap.round;
    final last = board.lastLine;
    final n = board.size;
    for (var l = 0; l < board.lineCount; l++) {
      final ((r1, c1), (r2, c2)) = DotsAndBoxesView._ends(l, n);
      final a = dot(r1, c1);
      var b = dot(r2, c2);
      if (!board.drawn(l) || l == drawing) {
        if (!thumbnail) canvas.drawLine(a, b, stroke(guide, width * 0.25));
        if (l != drawing) continue;
        b = Offset.lerp(a, b, progress)!;
      }
      if (l == last && l != drawing) {
        canvas.drawLine(
          a,
          b,
          stroke(highlight.withValues(alpha: 0.45), width * 2.6),
        );
      }
      final drawer = board.drawer(l);
      final color = drawer == null ? neutral : seatColors[drawer];
      canvas.drawLine(a, b, stroke(color, width));
    }
    final dotPaint = Paint()..color = dots;
    for (var r = 0; r <= n; r++) {
      for (var c = 0; c <= n; c++) {
        canvas.drawCircle(dot(r, c), width * 1.05, dotPaint);
      }
    }
  }

  bool _sameColors(List<Color> a, List<Color> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  @override
  bool shouldRepaint(_LinesPainter old) =>
      old.board != board ||
      old.cell != cell ||
      !_sameColors(old.seatColors, seatColors) ||
      old.neutral != neutral ||
      old.guide != guide ||
      old.highlight != highlight ||
      old.dots != dots ||
      old.thumbnail != thumbnail ||
      old.drawing != drawing ||
      old.progress != progress;
}
