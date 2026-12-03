import 'package:famchat/media/media_kit_video_player.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Linux copies hardware-decoded frames to memory; elsewhere libmpv picks', () {
    // hwdec=auto on Linux shows a blue box when VA-API decodes on NVIDIA and Flutter renders
    // through Mesa (see the top of media_kit_video_player.dart).
    expect(MediaKitVideoPlayer.configurationFor(TargetPlatform.linux).hwdec, 'auto-copy');
    expect(MediaKitVideoPlayer.configurationFor(TargetPlatform.windows).hwdec, isNull);
    expect(MediaKitVideoPlayer.configurationFor(TargetPlatform.linux).enableHardwareAcceleration, isTrue);
  });
}
