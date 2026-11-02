/// 跨平台视频播放控制器。
///
/// 播放器实现藏在 [VideoPlayerBackend] 后面，界面只依赖播放状态、控制方法与
/// 一个渲染 Widget。这样时间轴和字幕联动可以在不加载原生播放器的测试里验证。
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart' as media_kit_video;

import 'package:vsasr_app/src/player/frame_stepper.dart';
import 'package:vsasr_app/src/video/media_source.dart';
import 'package:vsasr_app/src/video/remote_source.dart';

typedef VideoOverlayBuilder = Widget Function(
  Future<void> Function() toggleFullscreen,
);

/// 播放器后端，供真实平台实现与测试替身共用。
abstract interface class VideoPlayerBackend {
  Widget buildVideo({VideoOverlayBuilder? overlayBuilder});

  Stream<Duration> get position;

  Stream<Duration> get duration;

  Stream<bool> get playing;

  Future<void> open(String path);

  Future<void> playOrPause();

  Future<void> seek(Duration position);

  Future<void> setRate(double rate);

  Future<void> dispose();
}

class VideoSubtitleTrackInfo {
  const VideoSubtitleTrackInfo({required this.id, this.title, this.language});

  final String id;
  final String? title;
  final String? language;
}

/// 原生播放器可选实现，用于枚举和选择视频内嵌字幕轨。
abstract interface class EmbeddedSubtitleTrackBackend {
  Stream<List<VideoSubtitleTrackInfo>> get embeddedSubtitleTracks;

  Future<void> selectEmbeddedSubtitleTrack(String? id);
}

/// 可选实现：把播放器的错误消息吐出来。
///
/// 「过期续播」要靠它：media_kit 遇到 403 不会让 [VideoPlayerBackend.open]
/// 抛异常，而是把错误塞进自己的错误流。做成独立接口而不是加进
/// [VideoPlayerBackend]，测试替身就不必为了一个可选能力跟着改。
abstract interface class PlaybackErrorSource {
  Stream<String> get errorMessages;
}

/// 原生播放器可选实现：报告当前媒体的真实帧率，供逐帧步进用。
///
/// 问不到时返回 null，控制器退回 [kDefaultFrameRate]；不要抛异常。
abstract interface class FrameRateBackend {
  Future<double?> probeFrameRate();
}

/// 原生播放器可选实现：设置音量（0-100 的百分比）。
///
/// 同 [FrameRateBackend] 的取舍：做成独立接口而不是加进 [VideoPlayerBackend]，
/// 测试替身不必为了一个可选能力跟着改。
abstract interface class VolumeBackend {
  /// 设置音量，入参 0-100（与 media_kit / libmpv 的取值一致）。
  Future<void> setVolume(double volume);
}

/// 基于 media_kit 的 Android / macOS / Windows 播放器后端。
class MediaKitVideoPlayerBackend
    implements
        VideoPlayerBackend,
        EmbeddedSubtitleTrackBackend,
        FrameRateBackend,
        VolumeBackend,
        PlaybackErrorSource {

  /// 读 libmpv 的 `container-fps`。文件刚打开时属性可能还没就绪，所以不在
  /// open() 里问，而是控制器第一次逐帧时再问（见 [VideoPlaybackController.stepFrames]）。
  @override
  Future<double?> probeFrameRate() async {
    final PlatformPlayer? platform = _player.platform;
    // getProperty 只有 libmpv 后端有（PlatformPlayer 基类没声明）。
    if (platform is! NativePlayer) return null;
    try {
      final String raw = await platform.getProperty('container-fps');
      final double? fps = double.tryParse(raw.trim());
      return fps != null && fps.isFinite && fps > 0 ? fps : null;
    } on Object {
      return null;
    }
  }

  MediaKitVideoPlayerBackend() {
    _videoController = media_kit_video.VideoController(_player);
  }

  final Player _player = Player();
  late final media_kit_video.VideoController _videoController;

  @override
  Widget buildVideo({VideoOverlayBuilder? overlayBuilder}) =>
      media_kit_video.Video(
        controller: _videoController,
        controls: overlayBuilder == null
            ? media_kit_video.NoVideoControls
            : (media_kit_video.VideoState state) =>
                  overlayBuilder(state.toggleFullscreen),
      );

  @override
  Stream<Duration> get position => _player.stream.position;

  @override
  Stream<Duration> get duration => _player.stream.duration;

  @override
  Stream<bool> get playing => _player.stream.playing;

  @override
  Stream<List<VideoSubtitleTrackInfo>> get embeddedSubtitleTracks =>
      _player.stream.tracks.map(
        (tracks) => tracks.subtitle
            .where((track) => track.id != 'auto' && track.id != 'no')
            .map(
              (track) => VideoSubtitleTrackInfo(
                id: track.id,
                title: track.title,
                language: track.language,
              ),
            )
            .toList(growable: false),
      );

  /// 打开一个媒体来源：既可以是本地文件路径，也可以是 http(s) 网络地址。
  @override
  Future<void> open(String path) async {
    await _player.open(Media(mediaSourceToUri(path)), play: false);
    await _player.setSubtitleTrack(SubtitleTrack.no());
  }

  @override
  Stream<String> get errorMessages => _player.stream.error;

  @override
  Future<void> selectEmbeddedSubtitleTrack(String? id) async {
    if (id == null) {
      await _player.setSubtitleTrack(SubtitleTrack.no());
      return;
    }
    final track = _player.state.tracks.subtitle
        .where((candidate) => candidate.id == id)
        .firstOrNull;
    if (track == null) throw StateError('内嵌字幕轨已不可用');
    await _player.setSubtitleTrack(track);
  }

  @override
  Future<void> playOrPause() => _player.playOrPause();

  @override
  Future<void> seek(Duration position) => _player.seek(position);

  @override
  Future<void> setRate(double rate) => _player.setRate(rate);

  @override
  Future<void> setVolume(double volume) => _player.setVolume(volume);

  @override
  Future<void> dispose() => _player.dispose();
}

/// 播放器的 UI 状态与控制入口。
class VideoPlaybackController extends ChangeNotifier {
  VideoPlaybackController({VideoPlayerBackend? backend})
    : _backend = backend ?? MediaKitVideoPlayerBackend() {
    _subscriptions = <StreamSubscription<dynamic>>[
      _backend.position.listen(_onPosition),
      _backend.duration.listen(_onDuration),
      _backend.playing.listen(_onPlaying),
    ];
    if (_backend is EmbeddedSubtitleTrackBackend) {
      final trackBackend = _backend as EmbeddedSubtitleTrackBackend;
      _subscriptions.add(
        trackBackend.embeddedSubtitleTracks.listen(_onEmbeddedSubtitleTracks),
      );
    }
    if (_backend is PlaybackErrorSource) {
      final errorBackend = _backend as PlaybackErrorSource;
      _subscriptions.add(errorBackend.errorMessages.listen(_onBackendError));
    }
  }

  final VideoPlayerBackend _backend;
  late final List<StreamSubscription<dynamic>> _subscriptions;
  final StreamController<String> _playbackErrors =
      StreamController<String>.broadcast();

  /// 播放器报出的错误消息。界面订阅它来判断是否需要「过期续播」。
  Stream<String> get playbackErrors => _playbackErrors.stream;

  String? _filePath;
  String? _pictureOverride;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  bool _playing = false;
  double _rate = 1.0;
  double _volume = 100.0;
  double _volumeBeforeMute = 100.0;
  bool _busy = false;
  double? _frameRate;
  String? _errorText;
  bool _disposed = false;
  List<VideoSubtitleTrackInfo> _embeddedSubtitleTracks = const [];
  String? _selectedEmbeddedSubtitleTrackId;
  Duration _lastPublishedPosition = Duration.zero;
  Duration _backendPosition = Duration.zero;
  Duration? _queuedSeek;
  Duration? _seekTarget;
  Future<void>? _seekOperation;
  Timer? _seekSettlement;
  int _mediaGeneration = 0;

  static const Duration _positionPublishInterval = Duration(milliseconds: 200);
  static const Duration _playbackEndNotificationWindow = Duration(
    milliseconds: 250,
  );

  /// 当前来源。[open] 接受本地路径与网络地址两种，所以名字不叫 filePath。
  String? get filePath => _filePath;

  /// 联机画面用的直链。本地只有声音时，画面来自它。
  String? get pictureOverride => _pictureOverride;

  bool get usingPictureOverride => _pictureOverride != null;

  /// 本地文件是不是「只有声音」。此时播放器没有画面，界面应改画波形。
  bool get isLocalAudioOnly =>
      !isNetworkMediaSource(_filePath) && isAudioOnlyFile(_filePath);

  /// 当前是不是网络串流。
  ///
  /// 抽帧、字幕缓存、离线识别都要读磁盘文件，网络流下必须让界面把这些入口收起来。
  /// 这里只看 [filePath]：联机画面是叠在本地文件上的，本地文件还在，
  /// 抽帧和导出照样可用。
  bool get isRemote => isNetworkMediaSource(_filePath);

  Duration get position => _position;

  /// 后端报告的实际位置，不能用尚未确认的跳转目标判断播放结束。
  Duration get actualPosition => _backendPosition;

  bool get seeking => _seekOperation != null || _seekTarget != null;

  Duration get duration => _duration;

  bool get playing => _playing;

  double get rate => _rate;

  /// 当前音量，范围 0-100。
  double get volume => _volume;

  /// 是否处于静音（音量为 0）。
  bool get muted => _volume <= 0;

  /// 已知的媒体帧率。未知时为 null，逐帧步进会退回到 [kDefaultFrameRate]。
  double? get frameRate => _frameRate;

  /// 媒体切换后由页面写入探测到的帧率；未探测到时传 null。
  set frameRate(double? value) {
    if (_frameRate == value) return;
    _frameRate = value;
    if (!_disposed) notifyListeners();
  }

  bool get busy => _busy;

  String? get errorText => _errorText;

  List<VideoSubtitleTrackInfo> get embeddedSubtitleTracks =>
      List.unmodifiable(_embeddedSubtitleTracks);

  String? get selectedEmbeddedSubtitleTrackId =>
      _selectedEmbeddedSubtitleTrackId;

  Widget buildVideo({VideoOverlayBuilder? overlayBuilder}) =>
      _backend.buildVideo(overlayBuilder: overlayBuilder);

  Future<void> open(String path) async {
    if (_disposed || _busy) return;
    _busy = true;
    _mediaGeneration++;
    _queuedSeek = null;
    _seekTarget = null;
    _seekSettlement?.cancel();
    _backendPosition = Duration.zero;
    _errorText = null;
    _filePath = path;
    // 换一条媒体就丢掉上一条的联机画面，否则会拿旧直链去配新文件。
    _pictureOverride = null;
    _position = Duration.zero;
    _lastPublishedPosition = Duration.zero;
    _duration = Duration.zero;
    _playing = false;
    _frameRate = null;
    _embeddedSubtitleTracks = const [];
    _selectedEmbeddedSubtitleTrackId = null;
    notifyListeners();
    try {
      await _backend.open(path);
    } on Object catch (error) {
      if (_disposed) return;
      _filePath = null;
      _errorText = '打开视频失败：$error';
    } finally {
      _busy = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> playOrPause() async {
    if (_disposed || _filePath == null || _busy) return;
    try {
      await _backend.playOrPause();
    } on Object catch (error) {
      if (_disposed) return;
      _errorText = '播放失败：$error';
      notifyListeners();
    }
  }

  /// 仅在正在播放时暂停，供页面切换和启动重任务前释放播放器资源。
  Future<void> pause() async {
    if (_disposed || _filePath == null || _busy || !_playing) return;
    try {
      await _backend.playOrPause();
    } on Object catch (error) {
      if (_disposed) return;
      _errorText = '暂停失败：$error';
      notifyListeners();
    }
  }

  Future<void> seek(Duration target) {
    if (_disposed || _filePath == null || _busy) return Future<void>.value();
    final Duration clamped = _clampPosition(target);
    _seekSettlement?.cancel();
    _seekTarget = clamped;
    _queuedSeek = clamped;
    // 立即发布目标，让连按基于新位置累加，而非重复使用滞后的原生位置。
    _position = clamped;
    _lastPublishedPosition = clamped;
    _errorText = null;
    // 先占用执行槽，再通知监听者，避免字幕循环等回调重入启动第二路 seek。
    final Future<void> operation;
    if (_seekOperation == null) {
      final completion = Completer<void>();
      operation = completion.future;
      _seekOperation = operation;
      unawaited(_drainSeeks(completion));
    } else {
      operation = _seekOperation!;
    }
    notifyListeners();
    return operation;
  }

  /// 逐帧步进，[frames] 为正前进、为负后退。
  ///
  /// media_kit 没有 AVPlayer 的 `stepByCount:`，只能按帧长 seek。
  /// 基于已发布的位置累加，连按时不会互相覆盖。
  Future<void> stepFrames(int frames) async {
    if (_disposed || _filePath == null) return;
    final int generation = _mediaGeneration;
    // 播放中逐帧没有意义：不先暂停，seek 刚落地就会被继续推进的播放位置冲掉。
    if (_playing) await pause();
    if (_frameRate == null) await _probeFrameRate(generation);
    if (_disposed || generation != _mediaGeneration) return;
    final FrameStepper stepper = FrameStepper(
      frameRate: _frameRate ?? kDefaultFrameRate,
    );
    await seek(
      stepper.step(current: _position, frames: frames, total: _duration),
    );
  }

  /// 向后端问一次真实帧率；问不到就继续用 [kDefaultFrameRate]。
  Future<void> _probeFrameRate(int generation) async {
    final VideoPlayerBackend backend = _backend;
    if (backend is! FrameRateBackend) return;
    // 两个接口没有继承关系，is! 只做运行时判断、不提升静态类型，需要显式转换
    // （同上面选内嵌字幕轨的写法）。
    final FrameRateBackend frameRateBackend = backend as FrameRateBackend;
    double? fps;
    try {
      fps = await frameRateBackend.probeFrameRate();
    } on Object {
      fps = null;
    }
    if (_disposed || generation != _mediaGeneration) return;
    if (fps == null || !fps.isFinite || fps <= 0) return;
    frameRate = fps;
  }

  Future<void> _drainSeeks(Completer<void> completion) async {
    try {
      while (!_disposed && _queuedSeek != null) {
        final target = _queuedSeek!;
        final generation = _mediaGeneration;
        _queuedSeek = null;
        try {
          await _backend.seek(target);
          if (_disposed || generation != _mediaGeneration) continue;
          if (_queuedSeek == null && _seekTarget != null) {
            // 部分后端先完成命令、后报告位置；短暂屏蔽旧位置，超时恢复真实位置。
            _seekSettlement = Timer(const Duration(seconds: 1), () {
              if (_disposed || generation != _mediaGeneration) return;
              _seekTarget = null;
              _onPosition(_backendPosition);
            });
          }
        } on Object catch (error) {
          if (_disposed || generation != _mediaGeneration) continue;
          if (_queuedSeek == null) {
            _seekTarget = null;
            _position = _backendPosition;
            _lastPublishedPosition = _position;
            _errorText = '跳转失败：$error';
            notifyListeners();
          }
        }
      }
    } finally {
      _seekOperation = null;
      completion.complete();
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> setRate(double value) async {
    if (_disposed || _filePath == null || _busy || value <= 0) return;
    try {
      await _backend.setRate(value);
      if (_disposed) return;
      _rate = value;
      notifyListeners();
    } on Object catch (error) {
      if (_disposed) return;
      _errorText = '调整倍速失败：$error';
      notifyListeners();
    }
  }

  /// 设置音量（0-100，超范围自动夹取）。后端不支持音量时只更新界面状态。
  Future<void> setVolume(double value) async {
    if (_disposed) return;
    final double clamped = value.clamp(0.0, 100.0).toDouble();
    if (clamped > 0) _volumeBeforeMute = clamped;
    if (clamped == _volume) return;
    _volume = clamped;
    notifyListeners();
    final VideoPlayerBackend backend = _backend;
    if (backend is! VolumeBackend) return;
    // 两个接口没有继承关系，is! 不提升静态类型，需要显式转换（同逐帧率的写法）。
    final VolumeBackend volumeBackend = backend as VolumeBackend;
    try {
      await volumeBackend.setVolume(clamped);
    } on Object catch (error) {
      if (_disposed) return;
      _errorText = '调整音量失败：$error';
      notifyListeners();
    }
  }

  /// 相对调整音量。↑/↓ 键每次 ±5。
  Future<void> adjustVolume(double delta) => setVolume(_volume + delta);

  /// 静音 / 恢复；恢复时回到静音前的音量（没记住就用满音量）。
  Future<void> toggleMute() =>
      setVolume(_volume > 0 ? 0 : (_volumeBeforeMute > 0 ? _volumeBeforeMute : 100));

  Future<void> selectEmbeddedSubtitleTrack(String? id) async {
    if (_disposed || _filePath == null || _busy) return;
    if (_backend is! EmbeddedSubtitleTrackBackend) return;
    final trackBackend = _backend as EmbeddedSubtitleTrackBackend;
    try {
      await trackBackend.selectEmbeddedSubtitleTrack(id);
      if (_disposed) return;
      _selectedEmbeddedSubtitleTrackId = id;
      _errorText = null;
      notifyListeners();
    } on Object catch (error) {
      if (_disposed) return;
      _errorText = '选择内嵌字幕失败：$error';
      notifyListeners();
    }
  }

  void _onEmbeddedSubtitleTracks(List<VideoSubtitleTrackInfo> tracks) {
    if (_disposed) return;
    _embeddedSubtitleTracks = List.unmodifiable(tracks);
    if (_selectedEmbeddedSubtitleTrackId != null &&
        !tracks.any((track) => track.id == _selectedEmbeddedSubtitleTrackId)) {
      _selectedEmbeddedSubtitleTrackId = null;
    }
    notifyListeners();
  }

  Duration _clampPosition(Duration target) {
    if (target.isNegative) return Duration.zero;
    if (_duration > Duration.zero && target > _duration) return _duration;
    return target;
  }

  void _onPosition(Duration value) {
    if (_disposed) return;
    final Duration next = _clampPosition(value);
    _backendPosition = next;
    final target = _seekTarget;
    if (target != null) {
      if ((next - target).abs() > const Duration(milliseconds: 500)) return;
      _seekTarget = null;
      _seekSettlement?.cancel();
    }
    _position = next;
    final Duration delta = next - _lastPublishedPosition;
    final Duration endWindowStart = _duration > _playbackEndNotificationWindow
        ? _duration - _playbackEndNotificationWindow
        : Duration.zero;
    final bool enteredEndWindow =
        _duration > Duration.zero &&
        next >= endWindowStart &&
        _lastPublishedPosition < endWindowStart;
    if (next > Duration.zero &&
        next != _duration &&
        !enteredEndWindow &&
        !delta.isNegative &&
        delta < _positionPublishInterval) {
      return;
    }
    _lastPublishedPosition = next;
    notifyListeners();
  }

  void _onDuration(Duration value) {
    if (_disposed) return;
    _duration = value.isNegative ? Duration.zero : value;
    _position = _clampPosition(_position);
    notifyListeners();
  }

  void _onPlaying(bool value) {
    if (_disposed) return;
    _playing = value;
    notifyListeners();
  }

  /// 播放器自身的错误不直接写到 [errorText]：网络流失败往往能靠换直链救回来，
  /// 先交给页面判断，页面不要救的时候再显示。
  void _onBackendError(String message) {
    if (_disposed || message.trim().isEmpty) return;
    _playbackErrors.add(message);
  }

  /// 叠加或撤销「联机画面」。
  ///
  /// [uri] 为空表示切回本地文件。换源会重置播放器内部状态，所以这里记下位置
  /// 与播放状态，重开后再跳回去——否则用户点一下「联网补画面」进度就归零了。
  ///
  /// 返回是否成功。失败时自动退回本地文件并写入 [errorText]。
  Future<bool> usePictureOverride(String? uri) async {
    if (_disposed || _busy) return false;
    final String? local = _filePath;
    if (local == null) return false;
    final String? next = (uri ?? '').trim().isEmpty ? null : uri!.trim();
    if (next == _pictureOverride) return true;

    final Duration resumeAt = _position;
    final bool wasPlaying = _playing;

    _busy = true;
    _mediaGeneration++;
    _queuedSeek = null;
    _seekTarget = null;
    _seekSettlement?.cancel();
    _backendPosition = Duration.zero;
    _lastPublishedPosition = Duration.zero;
    _errorText = null;
    _position = Duration.zero;
    _duration = Duration.zero;
    _playing = false;
    _embeddedSubtitleTracks = const [];
    _selectedEmbeddedSubtitleTrackId = null;
    notifyListeners();

    try {
      await _backend.open(next ?? local);
      await _restorePositionAfterSourceChange(resumeAt, wasPlaying);
      _pictureOverride = next;
    } on Object catch (error) {
      if (_disposed) return false;
      // 新画面打不开就退回本地文件，至少还能继续听。
      _pictureOverride = null;
      _errorText = next == null
          ? '切回本地文件失败：$error'
          : '联网补画面失败：$error';
      try {
        await _backend.open(local);
        await _restorePositionAfterSourceChange(resumeAt, wasPlaying);
      } on Object {
        // 本地也打不开时保留上面的错误说明。
      }
    } finally {
      _busy = false;
      if (!_disposed) notifyListeners();
    }
    return _pictureOverride == next;
  }

  Future<void> _restorePositionAfterSourceChange(
    Duration resumeAt,
    bool wasPlaying,
  ) async {
    if (resumeAt > Duration.zero) {
      await _backend.seek(resumeAt);
    }
    _position = resumeAt;
    _backendPosition = resumeAt;
    _lastPublishedPosition = resumeAt;
    if (wasPlaying) await _backend.playOrPause();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _queuedSeek = null;
    _seekSettlement?.cancel();
    for (final StreamSubscription<dynamic> subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    unawaited(_playbackErrors.close());
    unawaited(_backend.dispose());
    super.dispose();
  }
}
