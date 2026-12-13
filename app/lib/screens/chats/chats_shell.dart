import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../chat/providers.dart';
import '../../media/providers.dart';
import '../../push/providers.dart';
import '../../session/session_controller.dart';
import '../../settings/list_width.dart';
import '../../theme/tokens.dart';
import '../../widgets/brand_mark.dart';
import '../../widgets/common.dart';
import '../../widgets/person_avatar.dart';
import '../../window/title_bar.dart';
import '../../window/window_controls.dart';
import '../account_providers.dart';
import 'chat_list.dart';
import 'conversation_view.dart';
import 'pane_divider.dart';
import 'quick_switcher.dart';
import 'status_rail.dart';

/// "Ctrl" or "⌘" in shortcut hints.
String get shortcutModifier =>
    {TargetPlatform.macOS, TargetPlatform.iOS}.contains(defaultTargetPlatform) ? '⌘' : 'Ctrl';

/// Signed-in home. Phones: the chat list, or one conversation full screen. From [twoPaneWidth]:
/// the list and the open conversation side by side, split by a divider that resizes the list.
class ChatsShell extends ConsumerWidget {
  const ChatsShell({super.key, this.chatId, this.jumpTo});

  final String? chatId;

  /// A message to scroll to once the chat opens (from search).
  final String? jumpTo;

  static const twoPaneWidth = 720.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(meProvider); // keeps the stored name and admin flag current
    ref.watch(chatSyncProvider); // starts the chat engine
    ref.watch(mediaServiceProvider); // and the media pipeline (its outbox gate)
    ref.watch(notificationsProvider); // push registration, desktop notifications
    ref.watch(disappearSweepProvider); // expired disappearing messages, on resume
    ref.listen(familyApprovalsProvider, (_, next) {
      if (next case AsyncData(:final value)) {
        ref.read(rootMessengerKeyProvider).currentState?.showSnackBar(SnackBar(content: Text('${value.name} was approved')));
      }
    });
    final id = chatId;
    // Cmd on Apple platforms (where Ctrl+K and Ctrl+N edit text), Ctrl elsewhere.
    final apple = {TargetPlatform.macOS, TargetPlatform.iOS}.contains(defaultTargetPlatform);
    return CallbackShortcuts(
      bindings: {
        SingleActivator(LogicalKeyboardKey.keyK, control: !apple, meta: apple): () => showQuickSwitcher(context),
        SingleActivator(LogicalKeyboardKey.keyN, control: !apple, meta: apple): () => context.go('/new'),
        SingleActivator(LogicalKeyboardKey.keyF, control: !apple, meta: apple, shift: true): () => context.go('/search'),
        if (id != null)
          SingleActivator(LogicalKeyboardKey.keyF, control: !apple, meta: apple): () => context.go('/search?chat=$id'),
        if (id != null) const SingleActivator(LogicalKeyboardKey.escape): () => context.go('/'),
      },
      child: Focus(
        autofocus: true,
        child: LayoutBuilder(builder: (context, c) {
          final wide = c.maxWidth >= twoPaneWidth;
          if (!wide) {
            final theme = Theme.of(context);
            return id == null
                ? _SideSafe(
                    color: theme.scaffoldBackgroundColor,
                    // On a status column (iPhone Duo's outer screen) the list keeps its buttons there.
                    keepStatusRail: true,
                    child: const _ListPane(selectedId: null),
                  )
                : _SideSafe(
                    color: FamTokens.of(context).chatBackdrop,
                    // A status column (iPhone Duo's outer screen) is the conversation's to fill.
                    keepStatusRail: true,
                    child: ConversationView(key: ValueKey(id), chatId: id, jumpTo: jumpTo),
                  );
          }
          // Held like a book, a foldable's crease is the split: the list ends at the fold and the
          // conversation starts past it. Otherwise the divider sets the list's width.
          final fold = verticalFold(MediaQuery.displayFeaturesOf(context), c.biggest);
          final listWidth = fold?.left ?? clampListWidth(ref.watch(listWidthProvider), c.maxWidth);
          final backdrop = FamTokens.of(context).chatBackdrop;
          return Stack(fit: StackFit.expand, children: [
            Row(children: [
              // Each pane keeps only its own side's safe area: on an open iPhone Duo the Dynamic
              // Island sits on one side.
              SizedBox(
                width: listWidth,
                child: MediaQuery.removePadding(
                  context: context,
                  removeRight: true,
                  child: _SidebarPanel(child: _ListPane(selectedId: id, compact: true)),
                ),
              ),
              if (fold != null) SizedBox(width: fold.width, child: ColoredBox(color: backdrop)),
              Expanded(
                child: MediaQuery.removePadding(
                  context: context,
                  removeLeft: true,
                  child: _SideSafe(
                    color: backdrop,
                    child: id == null
                        ? const _WelcomePane()
                        : ConversationView(key: ValueKey(id), chatId: id, showBack: false, jumpTo: jumpTo),
                  ),
                ),
              ),
            ]),
            // The grab strip sits on the panel's right edge; the edge itself is the line. Not at a
            // fold, which fixes the split.
            if (fold == null)
              Positioned(
                left: listWidth - PaneDivider.grabWidth / 2,
                top: 0,
                bottom: 0,
                child: PaneDivider(shownWidth: listWidth, line: false),
              ),
          ]);
        }),
      ),
    );
  }
}

/// [child] clear of the screen's side insets (the notch or Dynamic Island of an iPhone held
/// sideways), with [color] running under them to the edge. With [keepStatusRail], a status column
/// down the right of an upright screen is left to [child], which lays out around it.
class _SideSafe extends StatelessWidget {
  const _SideSafe({required this.color, required this.child, this.keepStatusRail = false});

  final Color color;
  final Widget child;
  final bool keepStatusRail;

  @override
  Widget build(BuildContext context) {
    final p = MediaQuery.paddingOf(context);
    if (p.left == 0 && p.right == 0) return ColoredBox(color: color, child: child);
    final keepRight = keepStatusRail && statusRailWidth(MediaQuery.of(context)) != null;
    return ColoredBox(
      color: color,
      child: Padding(
        padding: EdgeInsets.only(left: p.left, right: keepRight ? 0 : p.right),
        child: MediaQuery.removePadding(context: context, removeLeft: true, removeRight: !keepRight, child: child),
      ),
    );
  }
}

/// The chat list on a wide window: a bar down the window's whole left side, top to bottom, with a
/// hairline on its right. Where the window is see-through it is translucent over a blur of the
/// desktop. On the desktop apps it draws its own part of the title bar, its header in the bar's
/// row, while it shows (not under another screen).
class _SidebarPanel extends StatefulWidget {
  const _SidebarPanel({required this.child});

  final Widget child;

  @override
  State<_SidebarPanel> createState() => _SidebarPanelState();
}

class _SidebarPanelState extends State<_SidebarPanel> {
  final _panelKey = GlobalKey();
  // The window's, on the desktop apps; null on phones and the web.
  final ChannelWindowControls? _window =
      windowChromeFor(defaultTargetPlatform) == WindowChrome.system ? null : WindowControls.instance;
  RRect? _blurred;
  bool _translucent = false, _alive = true, _inBar = false;
  double _claimed = 0;

  @override
  void initState() {
    super.initState();
    // After each frame's layout: the panel moves with route transitions and window resizes, and
    // the blur and the title bar follow it. Only changes go out.
    SchedulerBinding.instance.addPersistentFrameCallback((_) {
      if (_window != null) _syncBlur();
      _syncBar();
    });
  }

  @override
  void dispose() {
    _alive = false;
    if (_blurred != null) _window?.setBlur(const []);
    TitleBarSidebar.release(this);
    super.dispose();
  }

  // The bar's left part is the panel's while it shows at the window's left edge.
  void _syncBar() {
    if (!_alive) return;
    final box = _panelKey.currentContext?.findRenderObject() as RenderBox?;
    final width = _inBar && box != null && box.hasSize && box.attached && box.localToGlobal(Offset.zero).dx == 0
        ? box.size.width
        : 0.0;
    if (width == _claimed) return;
    _claimed = width;
    // After the frame: the bar rebuilds, which it can't mid-frame.
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!_alive || _claimed != width) return;
      width > 0 ? TitleBarSidebar.claim(this, width) : TitleBarSidebar.release(this);
    });
  }

  void _syncBlur() {
    if (!_alive) return;
    final box = _panelKey.currentContext?.findRenderObject() as RenderBox?;
    final area = _translucent && box != null && box.hasSize && box.attached
        ? RRect.fromRectAndRadius(box.localToGlobal(Offset.zero) & box.size, Radius.zero)
        : null;
    if (area == _blurred) return;
    _blurred = area;
    _window?.setBlur([?area]);
  }

  @override
  Widget build(BuildContext context) {
    final translucent = _window?.translucent;
    if (translucent == null) return _build(context, false);
    return ValueListenableBuilder(valueListenable: translucent, builder: (context, on, _) => _build(context, on));
  }

  Widget _build(BuildContext context, bool translucent) {
    _translucent = translucent;
    // Under another screen the panel doesn't show (its ticker mode is off), and leaves the bar.
    _inBar = TitleBarScope.heightOf(context) > 0 && TickerMode.valuesOf(context).enabled;
    final theme = Theme.of(context);
    final s = theme.colorScheme;
    final dark = s.brightness == Brightness.dark;
    final solid = sidebarPanel(context);
    final color = translucent ? solid.withValues(alpha: dark ? 0.62 : 0.55) : solid;
    // Below the top inset (a phone's status bar), save the desktop title bar, whose row the header
    // shares. Clear of a side inset too (an iPhone held sideways), with the panel's colour running
    // under it to the edge.
    final left = MediaQuery.paddingOf(context).left;
    final top = MediaQuery.paddingOf(context).top - TitleBarScope.heightOf(context);
    final onPanel = theme.copyWith(
      scaffoldBackgroundColor: Colors.transparent,
      colorScheme: s.copyWith(surface: solid),
      appBarTheme: theme.appBarTheme.copyWith(backgroundColor: Colors.transparent, scrolledUnderElevation: 0),
    );
    return DecoratedBox(
      key: _panelKey,
      decoration: BoxDecoration(
        color: color,
        border: Border(right: BorderSide(color: dark ? Colors.white.withValues(alpha: 0.08) : s.outlineVariant)),
      ),
      child: MediaQuery.removePadding(
        context: context,
        removeTop: true,
        removeLeft: true,
        child: Padding(
          padding: EdgeInsets.only(top: top, left: left),
          child: Theme(data: onPanel, child: widget.child),
        ),
      ),
    );
  }
}

class _ListPane extends ConsumerWidget {
  const _ListPane({required this.selectedId, this.compact = false});

  final String? selectedId;

  /// Beside a conversation: "Chats" in the bar with the buttons, not in large type under it.
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionProvider);
    final signedIn = session is SignedIn ? session.session : null;
    final admin = signedIn?.isAdmin ?? false;
    // Beside a conversation on the desktop apps, the header moves up into the title bar's row.
    final inBar = compact && TitleBarScope.heightOf(context) > 0;
    // A status column down the right (iPhone Duo's outer screen): New chat and Settings move into it,
    // under the clock, and the empty bar they leave goes to the list.
    final rail = compact ? null : statusRailWidth(MediaQuery.of(context));
    final settings = IconButton(
      tooltip: 'Settings',
      padding: EdgeInsets.zero,
      icon: PersonAvatar(
        label: signedIn?.name ?? '?',
        colorKey: signedIn?.userId ?? '',
        userId: signedIn?.userId,
        radius: 17,
      ),
      onPressed: () => context.go('/settings'),
    );
    final actions = [
      IconButton(
        tooltip: 'New chat',
        icon: const Icon(Icons.add_comment_outlined),
        onPressed: () => context.go('/new'),
      ),
      Padding(
        padding: EdgeInsets.only(left: Space.xs, right: compact ? 0 : Space.md),
        child: settings,
      ),
    ];
    final scaffold = Scaffold(
      // Beside a conversation the buttons share a row with the search field, like a sidebar's.
      appBar: compact || rail != null
          ? null
          : AppBar(
              // An open chat is a route above this one, which would give the list a back arrow.
              automaticallyImplyLeading: false,
              actions: actions,
            ),
      body: Column(children: [
        _ListHeader(title: !compact, actions: compact ? actions : null, inBar: inBar),
        if (ref.watch(notifyOfferProvider))
          NoticeCard(
            key: const Key('notify-offer'),
            icon: Icons.notifications_outlined,
            text: 'Get notified about new messages while FamChat is in the background.',
            actions: [
              TextButton(onPressed: () => ref.read(notifyOfferProvider.notifier).dismiss(), child: const Text('Not now')),
              TextButton(onPressed: () => ref.read(notifyOfferProvider.notifier).enable(), child: const Text('Turn on')),
            ],
          ),
        if (ref.watch(notificationsOffProvider))
          NoticeCard(
            key: const Key('notifications-off'),
            icon: Icons.notifications_off_outlined,
            text: "Notifications are off, so you won't hear about new messages.",
            actions: [
              TextButton(onPressed: () => ref.read(notificationsOffProvider.notifier).dismiss(), child: const Text('Not now')),
              TextButton(onPressed: () => _turnOnNotifications(context, ref), child: const Text('Turn on')),
            ],
          ),
        // Admin setup: the recovery code is the last resort if every admin device is lost.
        if (admin && ref.watch(meProvider).value?.recoveryCodeSet == false)
          NoticeCard(
            key: const Key('admin-setup-banner'),
            tone: NoticeTone.highlight,
            icon: Icons.key_rounded,
            text: 'Save your admin recovery code, and consider making a second admin.',
            actions: [
              TextButton(
                onPressed: () => context.go('/settings/families/1'),
                style: TextButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.onSecondaryContainer),
                child: const Text('Set up'),
              ),
            ],
          ),
        Expanded(child: ChatList(selectedId: selectedId)),
      ]),
    );
    if (rail == null) return scaffold;
    final newChat = (
      icon: RailIcons.compose,
      label: 'New chat',
      onTap: () => context.go('/new'),
      onLongPress: null,
    );
    return Material(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(
          child: MediaQuery.removePadding(
            context: context,
            removeRight: true,
            // With no bar above it, the header keeps clear of the top inset itself.
            child: SafeArea(bottom: false, child: scaffold),
          ),
        ),
        SizedBox(
          width: rail,
          child: StatusRail(
            actions: [newChat],
            more: newChat,
            foot: settings,
            bottom: MediaQuery.paddingOf(context).bottom + Space.sm,
          ),
        ),
      ]),
    );
  }
}

/// "Chats" in large type, and a search field that opens search.
class _ChatsTitle extends StatelessWidget {
  const _ChatsTitle({required this.size});

  final double size;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      header: true,
      child: Text('Chats', style: theme.textTheme.displaySmall?.copyWith(fontSize: size, color: theme.colorScheme.onSurface)),
    );
  }
}

class _ListHeader extends StatelessWidget {
  const _ListHeader({this.title = true, this.actions, this.inBar = false});

  /// "Chats" in large type above the search field.
  final bool title;

  /// Buttons after the search field, on its row.
  final List<Widget>? actions;

  /// Whether it sits in the title bar's row, as the sidebar's part of it ([TitleBarBand]).
  final bool inBar;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = theme.colorScheme;
    final search = Tooltip(
          message: 'Search people and messages ($shortcutModifier+Shift+F)',
          child: Material(
            // A tint of the text colour, so it reads on the page and on the window canvas alike.
            color: s.onSurface.withValues(alpha: 0.06),
            borderRadius: BorderRadius.circular(Radii.sm),
            child: InkWell(
              key: const Key('list-search'),
              borderRadius: BorderRadius.circular(Radii.sm),
              onTap: () => context.go('/search'),
              child: Semantics(
                button: true,
                label: 'Search people and messages',
                excludeSemantics: true,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: Space.md, vertical: 9),
                  child: Row(children: [
                    Icon(Icons.search_rounded, size: 20, color: s.onSurfaceVariant),
                    const SizedBox(width: Space.sm),
                    Text('Search', style: theme.textTheme.bodyLarge?.copyWith(color: s.onSurfaceVariant)),
                  ]),
                ),
              ),
            ),
          ),
        );
    final header = Padding(
      padding: EdgeInsets.fromLTRB(Space.lg, actions == null ? 0 : Space.md, actions == null ? Space.lg : Space.sm, Space.sm),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (title) ...[const _ChatsTitle(size: 32), const SizedBox(height: Space.sm)],
        Row(children: [
          Expanded(child: search),
          ...?actions,
        ]),
      ]),
    );
    return inBar ? TitleBarBand(child: header) : header;
  }
}

/// The right pane before a chat is picked.
/// Asks for notification permission; when the phone won't ask again, says where to turn them on
/// (on iPhone, opening FamChat's page in Settings).
Future<void> _turnOnNotifications(BuildContext context, WidgetRef ref) async {
  if (await ref.read(notificationsOffProvider.notifier).turnOn() || !context.mounted) return;
  final ios = defaultTargetPlatform == TargetPlatform.iOS;
  final open = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      key: const Key('notifications-blocked'),
      title: const Text('Turn on notifications'),
      content: Text(ios
          ? 'Notifications are turned off for FamChat. In Settings, tap Notifications and turn on Allow Notifications.'
          : "Notifications are turned off for FamChat. Open your phone's Settings, then Apps, FamChat, "
              'Notifications, and allow them. If your phone puts apps to sleep to save battery, '
              'set FamChat to Unrestricted there too.'),
      actions: [
        if (ios) TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
        TextButton(onPressed: () => Navigator.pop(context, ios), child: Text(ios ? 'Open Settings' : 'OK')),
      ],
    ),
  );
  if (open == true) await launchUrl(Uri.parse('app-settings:'));
}

class _WelcomePane extends StatelessWidget {
  const _WelcomePane();

  @override
  Widget build(BuildContext context) => ColoredBox(
        color: FamTokens.of(context).chatBackdrop,
        child: EmptyState(
          art: const BrandMark(size: 64),
          title: 'Pick a chat',
          body: 'Or start a new one. Press $shortcutModifier+K to jump to any chat.',
          action: OutlinedButton.icon(
            onPressed: () => context.go('/new'),
            icon: const Icon(Icons.add_comment_outlined),
            label: const Text('New chat'),
          ),
        ),
      );
}
