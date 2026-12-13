// A phone screen whose status bar runs down one side instead of across the top: iPhone Duo's
// outer screen keeps its clock and Wi-Fi in a column on the right, reported as a right inset the
// whole height of the screen. Only the top of that column is used, so a conversation puts its
// attach buttons and Send in the rest of it, under the clock, and the text field gains the width.
import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:material_ui/material_ui.dart';

import '../../theme/tokens.dart';

/// A right inset at least this wide on an upright screen is a status column; ordinary iPhones only
/// have side insets held sideways (the notch or Dynamic Island), and then the screen is wider than tall.
const minStatusRailWidth = 64.0;

/// The width of a status column down the right of an upright screen, or null when there is none.
double? statusRailWidth(MediaQueryData mq) {
  final p = mq.padding, size = mq.size;
  if (size.height <= size.width || p.left > 0 || p.right < minStatusRailWidth) return null;
  return p.right;
}

/// One of the rail's buttons.
typedef RailAction = ({IconData icon, String label, VoidCallback onTap, VoidCallback? onLongPress});

/// The status column below the clock: the [actions] in a pill above [foot], which sits
/// [bottom] above the column's foot to line up with the text field. When the pill doesn't fit
/// (the keyboard is up on a short screen), [more] stands in for it.
class StatusRail extends StatelessWidget {
  const StatusRail({super.key, required this.actions, required this.more, required this.foot, required this.bottom});

  final List<RailAction> actions;
  final RailAction more;
  /// Under the pill, level with the screen's bottom row: Send in a conversation.
  final Widget? foot;
  final double bottom;

  /// The status column's clock and Wi-Fi sit within this far from the top.
  static const statusHeight = 170.0;
  static const _button = 44.0, _gap = Space.sm;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget button(RailAction a) => Tooltip(
          message: a.label,
          child: Semantics(
            button: true,
            label: a.label,
            excludeSemantics: true,
            child: InkResponse(
              onTap: a.onTap,
              onLongPress: a.onLongPress,
              radius: _button / 2,
              child: SizedBox.square(
                dimension: _button,
                child: Icon(a.icon, size: 24, color: scheme.onSurfaceVariant),
              ),
            ),
          ),
        );
    Widget pill(List<RailAction> items) => DecoratedBox(
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(_button / 2 + 4),
          ),
          child: Padding(
            padding: const EdgeInsets.all(4),
            child: Column(mainAxisSize: MainAxisSize.min, children: [for (final a in items) button(a)]),
          ),
        );
    return LayoutBuilder(builder: (context, c) {
      final footHeight = foot == null ? 0.0 : _button + _gap;
      final room = c.maxHeight - statusHeight - bottom - footHeight;
      final full = actions.length * _button + 8;
      final items = room >= full ? actions : room >= _button + 8 ? [more] : const <RailAction>[];
      return Padding(
        padding: EdgeInsets.only(bottom: bottom),
        child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
          if (items.isNotEmpty) pill(items),
          if (foot != null) ...[const SizedBox(height: _gap), foot!],
        ]),
      );
    });
  }
}

/// The rail's icons: Apple's own, to sit beside the status column's clock and Wi-Fi.
abstract final class RailIcons {
  static const photos = CupertinoIcons.photo;
  static const camera = CupertinoIcons.camera;
  static const file = CupertinoIcons.paperclip;
  static const poll = CupertinoIcons.chart_bar;
  static const game = CupertinoIcons.gamecontroller;
  static const more = CupertinoIcons.add;
  static const compose = CupertinoIcons.square_pencil;
}
