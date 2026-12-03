// Photos in a conversation: the thumbnail inside a bubble, and the full-screen viewer.

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../chat/db/chat_db.dart';
import '../../chat/plaintext.dart';
import '../../media/file_actions.dart';
import '../../media/image_clipboard.dart';
import '../../media/media_service.dart';
import '../../media/providers.dart';
import '../../theme/tokens.dart';

const _maxThumbWidth = 260.0, _maxThumbHeight = 320.0;

/// The on-screen size of a photo bubble for an image of [width]×[height].
Size thumbSize(int width, int height) {
  final aspect = width / height;
  var w = _maxThumbWidth, h = w / aspect;
  if (h > _maxThumbHeight) {
    h = _maxThumbHeight;
    w = h * aspect;
  }
  return Size(w.clamp(80.0, _maxThumbWidth), h.clamp(60.0, _maxThumbHeight));
}

bool _isExpired(WidgetRef ref, PhotoBody body) {
  final expired = ref.watch(expiredMediaProvider).value ?? const <String>{};
  return expired.contains(body.mediaKey) || expired.contains(body.thumbKey);
}

class _Expired extends StatelessWidget {
  const _Expired({this.light = false});
  final bool light;

  @override
  Widget build(BuildContext context) {
    final color = light ? Colors.white70 : Theme.of(context).colorScheme.onSurfaceVariant;
    return Center(
      key: const Key('media-expired'),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Icon(Icons.hide_image_outlined, color: color),
        const SizedBox(height: 4),
        Text('Photo expired', style: TextStyle(color: color)),
      ]),
    );
  }
}

/// A photo's thumbnail: loading, shown, uploading (progress ring), expired or failed (tap retries).
class PhotoThumb extends ConsumerWidget {
  const PhotoThumb({super.key, required this.body, required this.messageId, required this.onOpen, this.size, this.radius});

  /// A tile in an album: this size (cropped to fill) and corner radius instead of the bubble's.
  final Size? size;
  final double? radius;

  final PhotoBody body;
  final String messageId;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final size = this.size ?? thumbSize(body.width, body.height);
    final progress = ref.watch(uploadProgressProvider(messageId)).value;
    final Widget child;
    VoidCallback? onTap;
    if (_isExpired(ref, body)) {
      child = const _Expired();
    } else {
      final thumb = ref.watch(mediaBytesProvider(body.thumbRef));
      switch (thumb) {
        case AsyncData(value: final Uint8List bytes):
          child = Image.memory(
            bytes,
            key: const Key('photo-thumb'),
            fit: BoxFit.cover,
            gaplessPlayback: true,
            cacheWidth: (size.width * 2).round(),
            errorBuilder: (_, _, _) => Icon(Icons.broken_image_outlined, color: scheme.onSurfaceVariant),
          );
          onTap = onOpen;
        case AsyncData():
          child = const _Expired();
        case AsyncError():
          child = Center(
            key: const Key('photo-error'),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.refresh, color: scheme.onSurfaceVariant),
              Text("Couldn't load photo", style: TextStyle(color: scheme.onSurfaceVariant)),
            ]),
          );
          onTap = () => ref.invalidate(mediaBytesProvider(body.thumbRef));
        default:
          child = const Center(child: SizedBox.square(dimension: 24, child: CircularProgressIndicator(strokeWidth: 2)));
      }
    }
    return Semantics(
      label: 'Photo',
      button: onTap != null,
      child: GestureDetector(
        onTap: onTap,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(radius ?? Radii.lg - 4),
          child: Container(
            width: size.width,
            height: size.height,
            color: scheme.surfaceContainerHigh,
            child: Stack(fit: StackFit.expand, children: [
              child,
              if (progress != null && progress < 1)
                ColoredBox(
                  color: Colors.black38,
                  child: Center(
                    child: CircularProgressIndicator(
                      key: const Key('upload-progress'),
                      value: progress == 0 ? null : progress,
                      color: Colors.white,
                    ),
                  ),
                ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// The full photo's bytes; null when it expired.
Future<Uint8List?> _loadFull(WidgetRef ref, PhotoBody body) {
  final media = ref.read(mediaServiceProvider);
  if (media == null) throw StateError('signed out');
  return media.load(body.fullRef);
}

String _savedName(String what, String ext, DateTime? at) {
  final t = at ?? DateTime.now();
  String two(int n) => n.toString().padLeft(2, '0');
  return 'FamChat $what ${t.year}-${two(t.month)}-${two(t.day)} ${two(t.hour)}.${two(t.minute)}.$ext';
}

/// The name a saved photo gets: "FamChat photo 2026-11-28 14.05.jpg".
String photoFileName(PhotoBody body, [DateTime? at]) => _savedName(
      'photo',
      switch (body.mime) { 'image/png' => 'png', 'image/webp' => 'webp', 'image/gif' => 'gif', _ => 'jpg' },
      at,
    );

/// The name a saved video gets: "FamChat video 2026-11-28 14.05.mp4".
String videoFileName(VideoBody body, [DateTime? at]) =>
    _savedName('video', switch (body.mime) { 'video/quicktime' => 'mov', 'video/webm' => 'webm', _ => 'mp4' }, at);

/// A photo or video message's body (an album item too), or null.
Plaintext? mediaBodyOf(MessageRow m) {
  if ((m.kind != 'photo' && m.kind != 'video') || m.body == null) return null;
  try {
    final p = Plaintext.decode(utf8.encode(m.body!));
    return p is PhotoBody || p is VideoBody ? p : null;
  } on FormatException {
    return null;
  }
}

/// "Save as…" for a photo or video message.
Future<void> saveMedia(BuildContext context, WidgetRef ref, MessageRow m) async {
  switch (mediaBodyOf(m)) {
    case final PhotoBody p:
      await savePhoto(context, ref, p);
    case final VideoBody v:
      await saveVideo(context, ref, v);
    default:
  }
}

/// "Copy image" for a photo message; nothing for anything else.
Future<void> copyPhotoMessage(BuildContext context, WidgetRef ref, MessageRow m) async {
  if (mediaBodyOf(m) case final PhotoBody p) await copyPhoto(context, ref, p);
}

/// "Save as…": a copy of the video where the person picks (the web downloads it).
Future<void> saveVideo(BuildContext context, WidgetRef ref, VideoBody body) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  final actions = ref.read(fileActionsProvider);
  void say(String text) => messenger?.showSnackBar(SnackBar(content: Text(text)));
  try {
    final media = ref.read(mediaServiceProvider);
    if (media == null) throw StateError('signed out');
    final bytes = await media.load(body.ref);
    if (bytes == null) return say('That video has expired.');
    if (await actions.save(name: videoFileName(body), mime: body.mime, bytes: bytes)) say('Saved');
  } catch (_) {
    say("Couldn't save that video.");
  }
}

/// Whether "Copy image" is offered here.
bool canCopyPhotos(WidgetRef ref) => ref.read(imageClipboardProvider).canCopy;

/// "Copy image": the full photo onto the clipboard.
Future<void> copyPhoto(BuildContext context, WidgetRef ref, PhotoBody body) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  void say(String text) => messenger?.showSnackBar(SnackBar(content: Text(text)));
  try {
    final bytes = await _loadFull(ref, body);
    if (bytes == null) return say('That photo has expired.');
    await ref.read(imageClipboardProvider).copy(bytes);
    say('Copied');
  } catch (_) {
    say("Couldn't copy that photo.");
  }
}

/// "Save as…": a copy of the full photo where the person picks (the web downloads it).
Future<void> savePhoto(BuildContext context, WidgetRef ref, PhotoBody body) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  final actions = ref.read(fileActionsProvider);
  void say(String text) => messenger?.showSnackBar(SnackBar(content: Text(text)));
  try {
    final bytes = await _loadFull(ref, body);
    if (bytes == null) return say('That photo has expired.');
    if (await actions.save(name: photoFileName(body), mime: body.mime, bytes: bytes)) say('Saved');
  } catch (_) {
    say("Couldn't save that photo.");
  }
}

/// Opens [body] full screen.
Future<void> showPhotoViewer(BuildContext context, PhotoBody body) =>
    Navigator.of(context).push(mediaViewerRoute((_) => PhotoViewer(body: body)));

/// A full-screen media route over the blurred, dimmed chat: it fades in, blur and all.
PageRoute<void> mediaViewerRoute(WidgetBuilder builder) => PageRouteBuilder<void>(
      opaque: false,
      pageBuilder: (context, _, _) => Stack(fit: StackFit.expand, children: [
        BackdropFilter(
          key: const Key('media-backdrop'),
          filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
          child: const ColoredBox(color: Color(0x73000000)),
        ),
        builder(context),
      ]),
      transitionsBuilder: (_, a, _, child) => FadeTransition(opacity: a, child: child),
    );

/// Whether this device mostly uses a mouse: the viewer shows its zoom bar and the pager its arrows.
bool get mouseFirst =>
    kIsWeb || {TargetPlatform.linux, TargetPlatform.macOS, TargetPlatform.windows}.contains(defaultTargetPlatform);

/// The full image over the blurred chat; the thumbnail shows while it downloads. Pinch, scroll or double-tap to
/// zoom and drag to pan; on desktop a zoom bar (−, slider, +, fit) and the +, − and 0 keys too.
class PhotoViewer extends ConsumerStatefulWidget {
  const PhotoViewer({super.key, required this.body, this.zoomBar});

  final PhotoBody body;

  /// Shows the zoom bar; null shows it on desktop and the web.
  final bool? zoomBar;

  static const minScale = 1.0, maxScale = 8.0;

  @override
  ConsumerState<PhotoViewer> createState() => _PhotoViewerState();
}

class _PhotoViewerState extends ConsumerState<PhotoViewer> {
  final _zoom = TransformationController();
  final _photo = GlobalKey();
  Size _viewport = Size.zero;
  Offset? _doubleTapAt;

  @override
  void dispose() {
    _zoom.dispose();
    super.dispose();
  }

  double get _scale => _zoom.value.getMaxScaleOnAxis();

  /// Zooms to [scale] keeping the scene point under [focus] (default: the middle) in place, and
  /// keeps the photo covering the viewport.
  void _zoomTo(double scale, [Offset? focus]) {
    final s = scale.clamp(PhotoViewer.minScale, PhotoViewer.maxScale);
    final v = _viewport;
    final f = focus ?? v.center(Offset.zero);
    final scene = _zoom.toScene(f);
    final tx = (f.dx - scene.dx * s).clamp(v.width * (1 - s), 0.0);
    final ty = (f.dy - scene.dy * s).clamp(v.height * (1 - s), 0.0);
    _zoom.value = Matrix4.identity()
      ..translateByDouble(tx, ty, 0, 1)
      ..scaleByDouble(s, s, 1, 1);
  }

  void _close() => Navigator.of(context).maybePop();

  /// A tap off the photo (on the blurred backdrop around it) closes the viewer.
  void _tapUp(TapUpDetails d) {
    final box = _photo.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    if (!(Offset.zero & box.size).contains(box.globalToLocal(d.globalPosition))) _close();
  }

  /// Right-click (or long-press) on the photo: Copy image and Save as….
  Future<void> _menuAt(Offset global) async {
    final overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
    final copy = canCopyPhotos(ref);
    final picked = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(global & Size.zero, Offset.zero & overlay.size),
      items: [
        if (copy)
          const PopupMenuItem(
            value: 'copy',
            child: ListTile(leading: Icon(Icons.copy_rounded), title: Text('Copy image')),
          ),
        const PopupMenuItem(
          value: 'save',
          child: ListTile(leading: Icon(Icons.download_rounded), title: Text('Save as…')),
        ),
      ],
    );
    if (!mounted) return;
    switch (picked) {
      case 'copy':
        await copyPhoto(context, ref, widget.body);
      case 'save':
        await savePhoto(context, ref, widget.body);
    }
  }

  /// A step of the zoom buttons and keys: ×1.5.
  void _step(int dir) => _zoomTo(dir > 0 ? _scale * 1.5 : _scale / 1.5);

  @override
  Widget build(BuildContext context) {
    final body = widget.body;
    final full = ref.watch(mediaBytesProvider(body.fullRef));
    final Widget content;
    var zoomable = false;
    if (_isExpired(ref, body)) {
      content = const _Expired(light: true);
    } else {
      switch (full) {
        case AsyncData(value: final Uint8List bytes):
          zoomable = true;
          content = LayoutBuilder(builder: (context, box) {
            _viewport = box.biggest;
            return GestureDetector(
              onTapUp: _tapUp,
              onSecondaryTapUp: (d) => unawaited(_menuAt(d.globalPosition)),
              onLongPressStart: (d) => unawaited(_menuAt(d.globalPosition)),
              onDoubleTapDown: (d) => _doubleTapAt = d.localPosition,
              // Double-tap: in to 2.5× where tapped, or back to fit.
              onDoubleTap: () => _zoomTo(_scale > 1.01 ? 1 : 2.5, _doubleTapAt),
              child: ListenableBuilder(
                listenable: _zoom,
                builder: (context, child) => MouseRegion(
                  cursor: _scale > 1.01 ? SystemMouseCursors.grab : MouseCursor.defer,
                  child: child,
                ),
                child: InteractiveViewer(
                  key: const Key('photo-zoom'),
                  transformationController: _zoom,
                  minScale: PhotoViewer.minScale,
                  maxScale: PhotoViewer.maxScale,
                  child: Center(
                    child: KeyedSubtree(
                      key: _photo,
                      child: Image.memory(
                        bytes,
                        key: const Key('photo-full'),
                        fit: BoxFit.contain,
                        errorBuilder: (_, _, _) =>
                            const Icon(Icons.broken_image_outlined, color: Colors.white70, size: 48),
                      ),
                    ),
                  ),
                ),
              ),
            );
          });
        case AsyncData():
          content = const _Expired(light: true);
        case AsyncError():
          content = Center(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Text("Couldn't load photo", style: TextStyle(color: Colors.white70)),
              TextButton(
                onPressed: () => ref.invalidate(mediaBytesProvider(body.fullRef)),
                child: const Text('Retry'),
              ),
            ]),
          );
        default:
          final thumb = ref.watch(mediaBytesProvider(body.thumbRef)).value;
          content = Stack(fit: StackFit.expand, children: [
            if (thumb != null)
              Center(
                child: AspectRatio(
                  aspectRatio: body.width / body.height,
                  child: Image.memory(thumb, fit: BoxFit.contain, errorBuilder: (_, _, _) => const SizedBox()),
                ),
              ),
            const Center(child: CircularProgressIndicator(color: Colors.white)),
          ]);
      }
    }
    final bar = zoomable && (widget.zoomBar ?? mouseFirst);
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): _close,
        if (zoomable) ...{
          const SingleActivator(LogicalKeyboardKey.equal): () => _step(1),
          const SingleActivator(LogicalKeyboardKey.equal, shift: true): () => _step(1),
          const SingleActivator(LogicalKeyboardKey.numpadAdd): () => _step(1),
          const SingleActivator(LogicalKeyboardKey.minus): () => _step(-1),
          const SingleActivator(LogicalKeyboardKey.numpadSubtract): () => _step(-1),
          const SingleActivator(LogicalKeyboardKey.digit0): () => _zoomTo(1),
        },
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          // The route behind blurs and dims the chat.
          backgroundColor: Colors.transparent,
          // Every child is positioned, so the stack fills the screen (the body's constraints are
          // loose: an unpositioned button would size it to the button).
          body: Stack(children: [
            // Loading, expired or failed: a tap anywhere but the retry button closes.
            Positioned.fill(
              child: zoomable ? content : GestureDetector(behavior: HitTestBehavior.opaque, onTap: _close, child: content),
            ),
            Positioned(
              top: 0,
              left: 0,
              child: SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: IconButton.filled(
                    tooltip: 'Close',
                    // Readable over a bright photo too.
                    style: IconButton.styleFrom(backgroundColor: Colors.black54, foregroundColor: Colors.white),
                    icon: const Icon(Icons.close_rounded),
                    onPressed: _close,
                  ),
                ),
              ),
            ),
            if (zoomable)
              Positioned(
                top: 0,
                right: 0,
                child: SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      if (canCopyPhotos(ref)) ...[
                        IconButton.filled(
                          key: const Key('photo-copy'),
                          tooltip: 'Copy image',
                          style: IconButton.styleFrom(backgroundColor: Colors.black54, foregroundColor: Colors.white),
                          icon: const Icon(Icons.copy_rounded),
                          onPressed: () => unawaited(copyPhoto(context, ref, body)),
                        ),
                        const SizedBox(width: 8),
                      ],
                      IconButton.filled(
                        key: const Key('photo-save'),
                        tooltip: 'Save as…',
                        style: IconButton.styleFrom(backgroundColor: Colors.black54, foregroundColor: Colors.white),
                        icon: const Icon(Icons.download_rounded),
                        onPressed: () => unawaited(savePhoto(context, ref, body)),
                      ),
                    ]),
                  ),
                ),
              ),
            if (bar)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Center(
                      child: ListenableBuilder(
                        listenable: _zoom,
                        builder: (context, _) => _ZoomBar(
                          scale: _scale,
                          onScale: _zoomTo,
                          onStep: _step,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ]),
        ),
      ),
    );
  }
}

/// − [slider] + 150% [fit], on a dark pill. The slider is logarithmic, so each step of it zooms by
/// the same factor.
class _ZoomBar extends StatelessWidget {
  const _ZoomBar({required this.scale, required this.onScale, required this.onStep});

  final double scale;
  final ValueChanged<double> onScale;
  final ValueChanged<int> onStep;

  @override
  Widget build(BuildContext context) {
    const lo = PhotoViewer.minScale, hi = PhotoViewer.maxScale;
    final t = (math.log(scale.clamp(lo, hi)) - math.log(lo)) / (math.log(hi) - math.log(lo));
    const white = Colors.white;
    return Container(
      key: const Key('photo-zoom-bar'),
      padding: const EdgeInsets.symmetric(horizontal: 6),
      decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.6), borderRadius: BorderRadius.circular(24)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        IconButton(
          tooltip: 'Zoom out',
          color: white,
          icon: const Icon(Icons.remove_rounded),
          onPressed: scale > lo + 0.001 ? () => onStep(-1) : null,
        ),
        // Narrow windows shrink the slider, not the buttons.
        Flexible(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 180),
            child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              activeTrackColor: white,
              inactiveTrackColor: Colors.white24,
              thumbColor: white,
              overlayColor: Colors.white12,
            ),
            child: Slider(
              key: const Key('photo-zoom-slider'),
              value: t,
              semanticFormatterCallback: (_) => '${(scale * 100).round()}%',
              onChanged: (v) => onScale(math.exp(math.log(lo) + v * (math.log(hi) - math.log(lo)))),
            ),
          ),
          ),
        ),
        IconButton(
          tooltip: 'Zoom in',
          color: white,
          icon: const Icon(Icons.add_rounded),
          onPressed: scale < hi - 0.001 ? () => onStep(1) : null,
        ),
        SizedBox(
          width: 48,
          child: Text(
            '${(scale * 100).round()}%',
            key: const Key('photo-zoom-percent'),
            textAlign: TextAlign.center,
            style: const TextStyle(color: white, fontFeatures: [FontFeature.tabularFigures()]),
          ),
        ),
        IconButton(
          tooltip: 'Fit to screen',
          color: white,
          icon: const Icon(Icons.fit_screen_rounded),
          onPressed: scale > lo + 0.001 ? () => onScale(lo) : null,
        ),
      ]),
    );
  }
}
