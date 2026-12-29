import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show Alignment;
import 'package:media_kit/media_kit.dart'
    show NativePlayer, Player, VideoParams;
import 'package:media_kit_video/media_kit_video.dart';

/// 驱动拒绝 libmpv 的 EGL 属性时，复用播放器和字幕层，只替换画面纹理。
class AndroidSoftwareOutput {
  static const _channel = MethodChannel('vsasr/software_output');
  // libmpv 的软件输出用旋转后的尺寸裁切未旋转帧，可能触发 mp_image_crop 断言。
  // 只清除输出侧的旋转标记，保留 video-params 中片源方向供 Flutter 绘制。
  static const orientationFilter = 'format=rotate=0';
  static bool _enabled = false;

  static bool get enabled => _enabled;
  static VideoControllerConfiguration get configuration => _enabled
      ? const VideoControllerConfiguration(vo: 'libmpv', hwdec: 'no')
      : const VideoControllerConfiguration();

  static Future<void> prepare() async {
    try {
      _enabled = await _channel.invokeMethod<bool>('needsFallback') == true;
    } on MissingPluginException {
      _enabled = false;
    } on PlatformException {
      _enabled = false;
    }
  }

  static Future<AndroidSoftwareOutput> attach(VideoController video) async {
    final platform = await video.platform.future;
    final native = video.player.platform;
    if (native is! NativePlayer) throw StateError('无法初始化软件画面');
    if (!(await native.getProperty('vf')).contains(orientationFilter)) {
      await native.command(['vf', 'add', orientationFilter]);
      if (!(await native.getProperty('vf')).contains(orientationFilter)) {
        throw StateError('无法设置视频方向');
      }
    }
    final id = await _channel.invokeMethod<int>('create', {
      'handle': await video.player.handle,
    });
    if (id == null) throw StateError('无法创建视频输出');
    return AndroidSoftwareOutput._(platform, id, video.player);
  }

  AndroidSoftwareOutput._(this._platform, this._id, Player player) {
    _platform.id.addListener(_selectTexture);
    _selectTexture();
    _params = player.stream.videoParams.listen(_resize);
    _resize(player.state.videoParams);
  }

  final PlatformVideoController _platform;
  final int _id;
  late final StreamSubscription<VideoParams> _params;
  (int, int)? _size;

  // 界面指定的是转正后的比例和对齐方式，纹理需要使用旋转前的坐标。
  static ({int turns, double? ratio, Alignment alignment}) geometry(
    VideoParams params,
    double? aspectRatio,
    Alignment alignment,
  ) {
    final turns = ((params.rotate ?? 0) ~/ 90) % 4;
    final width = params.dw ?? params.w ?? 0;
    final height = params.dh ?? params.h ?? 0;
    return (
      turns: turns,
      ratio: aspectRatio != null
          ? (turns.isOdd ? 1 / aspectRatio : aspectRatio)
          : width > 0 && height > 0
          ? width / height
          : null,
      alignment: switch (turns) {
        1 => Alignment(alignment.y, -alignment.x),
        2 => -alignment,
        3 => Alignment(-alignment.y, alignment.x),
        _ => alignment,
      },
    );
  }

  // Android 插件在旋转、切片及 Surface 重建时会重新发布纹理。
  void _selectTexture() {
    if (_platform.id.value != _id) _platform.id.value = _id;
  }

  void _resize(VideoParams params) {
    // 平台 rect 已交换横竖轴。相同显示尺寸的两部影片也可能有不同的编码尺寸。
    final width = params.dw ?? params.w ?? 0;
    final height = params.dh ?? params.h ?? 0;
    if (width <= 0 || height <= 0 || _size == (width, height)) return;
    _size = (width, height);
    unawaited(
      _channel
          .invokeMethod<void>('resize', {
            'id': _id,
            'width': width,
            'height': height,
          })
          .catchError((Object error) {
            debugPrint('Android video resize failed: $error');
          }),
    );
  }

  Future<void> close() async {
    _platform.id.removeListener(_selectTexture);
    await _params.cancel();
    await _channel.invokeMethod<void>('dispose', _id);
  }
}
