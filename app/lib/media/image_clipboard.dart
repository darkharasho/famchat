// Copying a photo to the clipboard ("Copy image"). macOS, Windows and iOS go through pasteboard;
// Linux through the runner's GTK clipboard (pasteboard can't write images there); the web as a PNG
// (the only image type browsers put on the clipboard). Android has no image clipboard here:
// pasteboard needs a FileProvider the app doesn't declare. A provider so tests swap in a fake.
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pasteboard/pasteboard.dart';

abstract interface class ImageClipboard {
  /// Whether this platform can put an image on the clipboard.
  bool get canCopy;

  /// Puts the encoded image [bytes] (JPEG, PNG, …) on the clipboard. Throws when it can't.
  Future<void> copy(Uint8List bytes);
}

class PlatformImageClipboard implements ImageClipboard {
  const PlatformImageClipboard();

  static const _linux = MethodChannel('famchat/clipboard');

  @override
  bool get canCopy => kIsWeb || defaultTargetPlatform != TargetPlatform.android;

  @override
  Future<void> copy(Uint8List bytes) async {
    if (kIsWeb) return Pasteboard.writeImage(await _png(bytes));
    if (defaultTargetPlatform == TargetPlatform.linux) {
      await _linux.invokeMethod<void>('writeImage', bytes);
      return;
    }
    await Pasteboard.writeImage(bytes);
  }

  static Future<Uint8List> _png(Uint8List bytes) async {
    final codec = await ui.instantiateImageCodec(bytes);
    final frame = await codec.getNextFrame();
    try {
      final data = await frame.image.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) throw StateError("couldn't encode PNG");
      return data.buffer.asUint8List();
    } finally {
      frame.image.dispose();
      codec.dispose();
    }
  }
}

final imageClipboardProvider = Provider<ImageClipboard>((ref) => const PlatformImageClipboard());
