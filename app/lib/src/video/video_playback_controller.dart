/// 跨平台视频播放控制器。
///
/// 播放器实现藏在 [VideoPlayerBackend] 后面，界面只依赖播放状态、控制方法与
/// 一个渲染 Widget。这样时间轴和字幕联动可以在不加载原生播放器的测试里验证。
library;

import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform, mapEquals;
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart' as media_kit_video;

import 'package:vsasr_app/src/audio/audio_decoder.dart';
import 'package:vsasr_app/src/library/android_media_documents.dart';
import 'package:vsasr_app/src/player/frame_stepper.dart';
import 'package:vsasr_app/src/ui/subtitle_labels.dart';
import 'package:vsasr_app/src/video/android_software_output.dart';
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

abstract interface class VideoDisplayBackend {
  Widget buildVideo({
    VideoOverlayBuilder? overlayBuilder,
    BoxFit fit = BoxFit.contain,
    Alignment alignment = Alignment.center,
    double? aspectRatio,
    bool showEmbeddedSubtitles = true,
  });
}

abstract interface class AudioTrackBackend {
  Stream<Map<String, String>> get audioTracks;
  Future<void> selectAudioTrack(String? id);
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

/// 解码后实际显示的宽高比，已应用像素比例和文件的旋转标记。
abstract interface class VideoGeometryBackend {
  Stream<double?> get displayAspectRatio;
}

/// 只由解码器确认自然播放结束，不能用暂停或接近片尾的进度代替。
abstract interface class PlaybackCompletionBackend {
  Stream<bool> get completed;
}

/// 基于 media_kit 的 Android / macOS / Windows 播放器后端。
class MediaKitVideoPlayerBackend
    implements
        VideoPlayerBackend,
        VideoDisplayBackend,
        VideoGeometryBackend,
        PlaybackCompletionBackend,
        AudioTrackBackend,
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
    _videoController = media_kit_video.VideoController(
      _player,
      configuration: AndroidSoftwareOutput.configuration,
    );
  }

  final Player _player = Player();
  late final media_kit_video.VideoController _videoController;
  Future<AndroidSoftwareOutput>? _softwareOutput;
  bool _disposed = false;

  int? get textureId => _videoController.id.value;

  ValueChanged<bool>? _reviewSeek;
  bool _observingSeek = false;
  bool _changedFrameDrop = false;

  // time-pos 在解码器拿到画面之前就可能回报目标位置。剪辑时另听
  // seeking，且仅对没有时序滤镜的素材跳过目标之前的解码帧。
  Future<void> setFrameReview(ValueChanged<bool>? report) async {
    final native = _player.platform;
    if (native is! NativePlayer || report == _reviewSeek) return;
    _reviewSeek = report;
    try {
      if (report == null) {
        if (_changedFrameDrop) {
          _changedFrameDrop = false;
          await native.setProperty('hr-seek-framedrop', 'no');
        }
        return;
      }
      if (!_observingSeek) {
        _observingSeek = true;
        await native.observeProperty('seeking', (value) async {
          _reviewSeek?.call(value == 'yes');
        });
      }
      final filters = await native.getProperty('vf');
      if (await native.getProperty('hr-seek-framedrop') == 'no' &&
          await native.getProperty('deinterlace') == 'no' &&
          (filters.isEmpty ||
              AndroidSoftwareOutput.enabled &&
                  filters == AndroidSoftwareOutput.orientationFilter) &&
          _reviewSeek == report) {
        _changedFrameDrop = true;
        await native.setProperty('hr-seek-framedrop', 'yes');
      }
    } on Object {
      // 旧后端或正在关闭的播放器仍沿用原有的精确定位。
    }
  }

  @override
  Stream<bool> get completed => _player.stream.completed;

  @override
  Widget buildVideo({
    VideoOverlayBuilder? overlayBuilder,
    BoxFit fit = BoxFit.contain,
    Alignment alignment = Alignment.center,
    double? aspectRatio,
    bool showEmbeddedSubtitles = true,
  }) {
    final geometry = AndroidSoftwareOutput.enabled
        ? AndroidSoftwareOutput.geometry(
            _player.state.videoParams,
            aspectRatio,
            alignment,
          )
        : null;
    final video = media_kit_video.Video(
      controller: _videoController,
      subtitleViewConfiguration: showEmbeddedSubtitles
          ? const media_kit_video.SubtitleViewConfiguration()
          : const media_kit_video.SubtitleViewConfiguration(visible: false),
      fit: fit,
      alignment: geometry?.alignment ?? alignment,
      aspectRatio: geometry?.ratio ?? aspectRatio,
      controls: overlayBuilder == null
          ? media_kit_video.NoVideoControls
          : (media_kit_video.VideoState state) {
              final overlay = overlayBuilder(state.toggleFullscreen);
              return geometry == null
                  ? overlay
                  : RotatedBox(quarterTurns: -geometry.turns, child: overlay);
            },
    );
    return geometry == null
        ? video
        : RotatedBox(quarterTurns: geometry.turns, child: video);
  }

  @override
  Stream<Duration> get position => _player.stream.position;

  @override
  Stream<Duration> get duration => _player.stream.duration;

  @override
  Stream<bool> get playing => _player.stream.playing;

  @override
  Stream<double?> get displayAspectRatio => _player.stream.videoParams.map((
    params,
  ) {
    final width = params.dw ?? params.w;
    final height = params.dh ?? params.h;
    if (width == null || height == null || width <= 0 || height <= 0) {
      return null;
    }
    return (params.rotate ?? 0) % 180 == 90 ? height / width : width / height;
  });

  @override
  Stream<Map<String, String>> get audioTracks =>
      _player.stream.tracks.map(_audioLabels);

  static Map<String, String> _audioLabels(Tracks tracks) {
    final audio = tracks.audio.where((t) => t.id != 'auto' && t.id != 'no');
    return {
      for (final (index, track) in audio.indexed)
        track.id: {
          '音轨 ${index + 1}',
          if (track.language?.isNotEmpty ?? false)
            subtitleLanguageName(track.language),
          if (track.title?.isNotEmpty ?? false) track.title!,
        }.join(' · '),
    };
  }

  static bool _hasMediaTracks(Tracks tracks) =>
      tracks.audio.any((t) => t.id != 'auto' && t.id != 'no') ||
      tracks.video.any((t) => t.id != 'auto' && t.id != 'no');

  // open 先返回，随后才会收到真实轨道。不能把重置时的空列表当成无声视频。
  Future<Map<String, String>?> localAudioTracks() async {
    var tracks = _player.state.tracks;
    if (!_hasMediaTracks(tracks)) {
      try {
        tracks = await _player.stream.tracks
            .firstWhere(_hasMediaTracks)
            .timeout(const Duration(seconds: 2));
      } on Object {
        return null;
      }
    }
    return _audioLabels(tracks);
  }

  Future<AudioStreamSelection?> resolveAudioTrack(
    List<String> ids,
    String? requested,
  ) async {
    if (ids.isEmpty) return null;
    if (ids.length == 1) return const AudioStreamSelection();
    final native = _player.platform;
    if (native is! NativePlayer) return null;
    // 自动模式下 state.track.audio 只表示用户选了 auto，实际播放的可能是第二轨。
    // 轨道列表可能先于解复用器真正选轨，暂时查不到时不能猜测第一轨。
    for (var attempt = 0; !_disposed && attempt < 20; attempt++) {
      final id = await native.getProperty('current-tracks/audio/id');
      final index = ids.indexOf(id);
      if (index >= 0 && (requested == null || id == requested)) {
        final source = int.tryParse(
          await native.getProperty('current-tracks/audio/src-id'),
        );
        return AudioStreamSelection(
          index: index,
          sourceId: source != null && source > 0 ? source : null,
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    return null;
  }

  @override
  Future<void> selectAudioTrack(String? id) => _player.setAudioTrack(
    id == null
        ? AudioTrack.auto()
        : _player.state.tracks.audio.firstWhere(
            (track) => track.id == id,
            // 片尾 media_kit 已清空元数据，mpv 仍接受本片已校验的 aid。
            orElse: () => AudioTrack(id, null, null),
          ),
  );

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
  Future<void> open(
    String path, {
    Duration? initialPosition,
    String? initialSubtitleTrack,
  }) async {
    if (AndroidMediaDocuments.manages(path) &&
        !await AndroidMediaDocuments.available(path, restore: true)) {
      throw StateError('无法读取视频，请重新选择原文件并允许访问');
    }
    if (_disposed) return;
    if (AndroidSoftwareOutput.enabled) {
      final attaching = _softwareOutput ??= AndroidSoftwareOutput.attach(
        _videoController,
      );
      try {
        await attaching;
      } catch (_) {
        if (_softwareOutput == attaching) _softwareOutput = null;
        rethrow;
      }
      if (_disposed) return;
    }
    // 在解复用前选中上次使用的轨道，否则冷启动直接续播会漏掉
    // 横跨续播点的字幕包。未指定或播放器不支持时沿用原有的选轨流程。
    final native = _player.platform;
    final id = int.tryParse(initialSubtitleTrack ?? '');
    if (defaultTargetPlatform == TargetPlatform.macOS &&
        native is NativePlayer &&
        !isNetworkMediaSource(path)) {
      // mpv 会沿用前一部影片手动设置的 aid。先还原自动，再按本片的历史选轨。
      await native.setProperty('aid', 'auto');
    }
    var selected = false;
    if (id != null && id > 0 && native is NativePlayer) {
      try {
        await native.setProperty('sid', '$id');
        selected = true;
      } on Object {
        // 旧后端仍可在轨道列表就绪后选轨。
      }
    }
    if (_disposed) return;
    await _player.open(
      Media(mediaSourceToUri(path), start: initialPosition),
      play: false,
    );
    if (!selected) await _player.setSubtitleTrack(SubtitleTrack.no());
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
    // 重复 setSubtitleTrack 会先清空当前句。已在 open 时选中则只同步界面。
    final native = _player.platform;
    if ((defaultTargetPlatform == TargetPlatform.android ||
            defaultTargetPlatform == TargetPlatform.macOS) &&
        native is NativePlayer) {
      try {
        if (await native.getProperty('sid') == id) return;
      } on Object {
        // 仍可通过标准接口切换。
      }
    }
    await _player.setSubtitleTrack(track);
  }

  // 片尾回跳时 mpv 可能已经自动恢复。显式设置目标状态，避免 cycle pause
  // 将刚回到入点的播放器再次暂停。
  @override
  Future<void> playOrPause() =>
      _player.state.playing ? _player.pause() : _player.play();

  @override
  Future<void> seek(Duration position) => _player.seek(position);

  @override
  Future<void> setRate(double rate) => _player.setRate(rate);

  @override
  Future<void> setVolume(double volume) => _player.setVolume(volume);

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    try {
      final output = await _softwareOutput;
      if (output != null) {
        try {
          await _player.stop();
        } finally {
          await output.close();
        }
      }
    } finally {
      await _player.dispose();
    }
  }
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
    if (_backend case final PlaybackCompletionBackend source) {
      _subscriptions.add(source.completed.listen(_onCompleted));
    }
    if (_backend is VideoGeometryBackend) {
      final geometry = _backend as VideoGeometryBackend;
      _subscriptions.add(
        geometry.displayAspectRatio.listen((ratio) {
          if (_disposed || _filePath == null || isLocalAudioOnly) return;
          final next = ratio != null && ratio.isFinite && ratio > 0
              ? ratio
              : null;
          if (next == _displayAspectRatio) return;
          _displayAspectRatio = next;
          notifyListeners();
        }),
      );
    }
    if (_backend is AudioTrackBackend) {
      final audio = _backend as AudioTrackBackend;
      _subscriptions.add(
        audio.audioTracks.listen((tracks) {
          if (_disposed || mapEquals(_audioTracks, tracks)) return;
          // eof-reached 会合成一次空列表，回退播放不会重新发布轨道。
          // 保留当前本地文件的选轨，真正换片由 open 重置。
          if (_probeLocalAudio && _completed && tracks.isEmpty) return;
          _audioTracks = Map.unmodifiable(tracks);
          if (!tracks.containsKey(_audioTrackId)) _audioTrackId = null;
          if (!_busy &&
              !_switchingAudio &&
              tracks.isNotEmpty &&
              _filePath != null &&
              !isRemote) {
            unawaited(_resolveAudio(_audioTrackId));
          }
          notifyListeners();
        }),
      );
    }
    if (_backend is EmbeddedSubtitleTrackBackend) {
      final trackBackend = _backend as EmbeddedSubtitleTrackBackend;
      _subscriptions.add(
        trackBackend.embeddedSubtitleTracks.listen(_onEmbeddedSubtitleTracks),
      );
    }
    if (defaultTargetPlatform == TargetPlatform.macOS &&
        _backend is MediaKitVideoPlayerBackend) {
      // 暂停选轨、定位时字幕可能晚于位置回报，不能等下一次播放时钟刷新。
      _subscriptions.add(
        _backend._player.stream.subtitle.listen((_) {
          if (!_disposed &&
              !_busy &&
              _selectedEmbeddedSubtitleTrackId != null) {
            notifyListeners();
          }
        }),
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
  bool _pictureFailed = false;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  bool _playing = false;
  bool _completed = false;
  double _rate = 1.0;
  double _volume = 100.0;
  double _volumeBeforeMute = 100.0;
  bool _busy = false;
  double? _frameRate;
  double? _displayAspectRatio;
  String? _errorText;
  bool _networkFailed = false;
  bool _disposed = false;
  Map<String, String> _audioTracks = const {};
  String? _audioTrackId;
  AudioStreamSelection? _audioStream = const AudioStreamSelection();
  bool _switchingAudio = false;
  int _audioRequest = 0;
  bool _noAudio = false;
  List<VideoSubtitleTrackInfo> _embeddedSubtitleTracks = const [];
  String? _selectedEmbeddedSubtitleTrackId;
  Duration _lastPublishedPosition = Duration.zero;
  Duration _backendPosition = Duration.zero;
  Duration? _queuedSeek;
  Duration? _seekTarget;
  Future<void>? _seekOperation;
  Future<void>? _frameOperation;
  Future<void>? _rateProbe;
  int _pendingFrames = 0;
  Duration? _stepTolerance;
  Timer? _seekSettlement;
  int _mediaGeneration = 0;
  Timer? _frameDelay;
  bool _locatingFrame = false;

  bool get locatingFrame => _locatingFrame && !_busy && !_playing;

  void setFrameReview(bool enabled) {
    final backend = _backend;
    if (_disposed ||
        defaultTargetPlatform != TargetPlatform.macOS ||
        backend is! MediaKitVideoPlayerBackend) {
      return;
    }
    final active =
        enabled && _filePath != null && !isRemote && !isLocalAudioOnly;
    if (!active) {
      _frameDelay?.cancel();
      _locatingFrame = false;
    }
    unawaited(backend.setFrameReview(active ? _trackFrameSeek : null));
  }

  void _trackFrameSeek(bool seeking) {
    if (_disposed) return;
    _frameDelay?.cancel();
    // 很快就能显示的画面不闪动提示，定位中的连按仍可继续累加。
    if (seeking) {
      _frameDelay = Timer(const Duration(milliseconds: 120), () {
        if (_disposed || _locatingFrame || _playing || _busy) return;
        _locatingFrame = true;
        notifyListeners();
      });
    } else if (_locatingFrame) {
      _locatingFrame = false;
      notifyListeners();
    }
  }

  static const Duration _positionPublishInterval = Duration(milliseconds: 200);
  static const Duration _playbackEndNotificationWindow = Duration(
    milliseconds: 250,
  );

  /// 当前来源。[open] 接受本地路径与网络地址两种，所以名字不叫 filePath。
  String? get filePath => _filePath;

  /// 联机画面用的直链。本地只有声音时，画面来自它。
  String? get pictureOverride => _pictureOverride;

  bool get usingPictureOverride => _pictureOverride != null;

  /// 附加画面失败但本地音轨可用，不能用阻断播放的 errorText 表达。
  bool get restoredLocalAudio => _pictureFailed && !_busy && _errorText == null;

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

  bool get completed => _completed;

  /// macOS 画中画只读取本播放器注册的那一张纹理。
  int? get textureId =>
      _backend is MediaKitVideoPlayerBackend ? _backend.textureId : null;

  double get rate => _rate;

  double? get displayAspectRatio => _displayAspectRatio;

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

  bool get networkFailed => _networkFailed;

  String? get errorText =>
      _networkFailed ? '无法打开网络流，请检查网络或确认网址仍然有效' : _errorText;

  List<VideoSubtitleTrackInfo> get embeddedSubtitleTracks =>
      List.unmodifiable(_embeddedSubtitleTracks);

  String? get selectedEmbeddedSubtitleTrackId =>
      _selectedEmbeddedSubtitleTrackId;

  /// Mac 影院直接排版解码器的当前句。空串表示句间空隙，null 表示不接管绘制。
  String? get embeddedSubtitleText {
    if (_selectedEmbeddedSubtitleTrackId == null ||
        defaultTargetPlatform != TargetPlatform.macOS ||
        _backend is! MediaKitVideoPlayerBackend) {
      return null;
    }
    return _backend._player.state.subtitle
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .join('\n');
  }

  Map<String, String> get audioTracks => _audioTracks;
  String? get audioTrackId => _audioTrackId;
  AudioStreamSelection? get audioStream => _audioStream;
  bool get switchingAudio => _switchingAudio;
  bool get noAudio => _noAudio;

  String? get recognitionTrackName {
    final index = _audioStream?.index;
    if (defaultTargetPlatform != TargetPlatform.macOS ||
        isRemote ||
        _audioTracks.length < 2 ||
        index == null ||
        index < 0 ||
        index >= _audioTracks.length) {
      return null;
    }
    return _audioTracks.values.elementAt(index);
  }

  bool get _probeLocalAudio =>
      defaultTargetPlatform == TargetPlatform.macOS &&
      !isRemote &&
      _backend is MediaKitVideoPlayerBackend;

  Future<void> _restoreAudio(int? index) async {
    if (_probeLocalAudio) {
      final tracks = await (_backend as MediaKitVideoPlayerBackend)
          .localAudioTracks();
      if (_disposed) return;
      _noAudio = tracks != null && tracks.isEmpty;
      if (tracks != null) _audioTracks = Map.unmodifiable(tracks);
      if (_audioTracks.isEmpty) {
        _audioStream = null;
        return;
      }
    }
    if (_audioTracks.isEmpty || _backend is! AudioTrackBackend) return;
    final valid = index != null && index >= 0 && index < _audioTracks.length;
    final id = valid ? _audioTracks.keys.elementAt(index) : null;
    await _resolveAudio(id, select: id != null);
  }

  Future<void> selectAudioTrack(String? id) async {
    if (_disposed ||
        _busy ||
        _filePath == null ||
        _backend is! AudioTrackBackend) {
      return;
    }
    if (id != null && !_audioTracks.containsKey(id)) return;
    await _resolveAudio(id, select: true);
  }

  Future<void> _resolveAudio(String? id, {bool select = false}) async {
    final generation = _mediaGeneration;
    final request = ++_audioRequest;
    bool current() =>
        !_disposed &&
        _mediaGeneration == generation &&
        request == _audioRequest;
    _switchingAudio = true;
    if (!_busy) notifyListeners();
    try {
      if (select) {
        await (_backend as AudioTrackBackend).selectAudioTrack(id);
        if (!current()) return;
      }
      final ids = _audioTracks.keys.toList();
      final stream = _probeLocalAudio
          ? await (_backend as MediaKitVideoPlayerBackend).resolveAudioTrack(
              ids,
              id,
            )
          : AudioStreamSelection(index: id == null ? 0 : ids.indexOf(id));
      if (!current()) return;
      _noAudio = false;
      _audioStream = stream;
      _audioTrackId = id;
      if (select) _errorText = null;
    } on Object catch (error) {
      if (!current()) return;
      if (select) _errorText = '切换音轨失败：$error';
    } finally {
      if (current()) {
        _switchingAudio = false;
        if (!_busy) notifyListeners();
      }
    }
  }

  /// 让手机端把内嵌字幕放进与本地字幕相同的可用区域。文本仍由播放器解码。
  Widget? embeddedSubtitleView(TextScaler scaler) {
    final backend = _backend;
    if (_selectedEmbeddedSubtitleTrackId == null ||
        backend is! MediaKitVideoPlayerBackend) {
      return null;
    }
    return media_kit_video.SubtitleView(
      controller: backend._videoController,
      configuration: media_kit_video.SubtitleViewConfiguration(
        textScaler: scaler.clamp(minScaleFactor: 1, maxScaleFactor: 1.3),
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
        style: const TextStyle(
          fontSize: 17,
          height: 1.4,
          color: Colors.white,
          backgroundColor: Colors.black54,
        ),
      ),
    );
  }

  Widget buildVideo({
    VideoOverlayBuilder? overlayBuilder,
    BoxFit fit = BoxFit.contain,
    Alignment alignment = Alignment.center,
    double? aspectRatio,
    bool showEmbeddedSubtitles = true,
  }) => _backend is VideoDisplayBackend
      ? (_backend as VideoDisplayBackend).buildVideo(
          overlayBuilder: overlayBuilder,
          showEmbeddedSubtitles: showEmbeddedSubtitles,
          fit: fit,
          alignment: alignment,
          aspectRatio: aspectRatio,
        )
      : _backend.buildVideo(overlayBuilder: overlayBuilder);

  Future<void> open(
    String path, {
    Duration? initialPosition,
    String? initialSubtitleTrack,
    int? initialAudioTrackIndex,
  }) async {
    if (_disposed || _busy) return;
    _busy = true;
    _mediaGeneration++;
    _frameOperation = null;
    _rateProbe = null;
    _pendingFrames = 0;
    _queuedSeek = null;
    _seekTarget = null;
    _seekSettlement?.cancel();
    _backendPosition = Duration.zero;
    _errorText = null;
    _filePath = path;
    _networkFailed = false;
    _completed = false;
    _displayAspectRatio = null;
    // 换一条媒体就丢掉上一条的联机画面，否则会拿旧直链去配新文件。
    _pictureOverride = null;
    _pictureFailed = false;
    _position = Duration.zero;
    _lastPublishedPosition = Duration.zero;
    _duration = Duration.zero;
    _playing = false;
    _frameRate = null;
    _audioTracks = const {};
    _audioTrackId = null;
    _switchingAudio = false;
    _noAudio = false;
    _audioStream = _probeLocalAudio ? null : const AudioStreamSelection();
    _embeddedSubtitleTracks = const [];
    _selectedEmbeddedSubtitleTrackId = null;
    notifyListeners();
    try {
      if (_backend is MediaKitVideoPlayerBackend) {
        await _backend.open(
          path,
          initialPosition: initialPosition,
          initialSubtitleTrack: initialSubtitleTrack,
        );
      } else {
        await _backend.open(path);
      }
      if (!_disposed) await _restoreAudio(initialAudioTrackIndex);
    } on Object catch (error) {
      if (_disposed) return;
      if (isRemote) {
        _networkFailed = true;
      } else {
        _filePath = null;
        _errorText = '打开视频失败：$error';
      }
    } finally {
      _busy = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> playOrPause() async {
    if (_disposed || _filePath == null || _busy || _networkFailed) return;
    try {
      await _backend.playOrPause();
    } on Object catch (error) {
      if (_disposed) return;
      if (isRemote) {
        _networkFailed = true;
        _playing = false;
      } else {
        _errorText = '播放失败：$error';
      }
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
    _pendingFrames = 0;
    return _seek(target);
  }

  Future<void> _seek(Duration target, {Duration? stepTolerance}) {
    if (_disposed || _filePath == null || _busy || _networkFailed) {
      return Future<void>.value();
    }
    final Duration clamped = _clampPosition(target);
    _seekSettlement?.cancel();
    _seekTarget = clamped;
    _stepTolerance = stepTolerance;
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
  Future<void> stepFrames(int frames) {
    if (_disposed || _filePath == null || _busy || frames == 0) {
      return Future<void>.value();
    }
    _pendingFrames += frames;
    return _frameOperation ??= _stepPendingFrames(_mediaGeneration);
  }

  Future<void> _stepPendingFrames(int generation) async {
    try {
      // 连按时只暂停、探测一次，避免两个 playOrPause 把播放器重新启动。
      await pause();
      if (_disposed || generation != _mediaGeneration) return;
      final audio = isLocalAudioOnly && !usingPictureOverride;
      if (!audio) await ensureFrameRate();
      final stepper = FrameStepper(
        frameRate: audio ? 100 : _frameRate ?? kDefaultFrameRate,
      );
      while (!_disposed &&
          generation == _mediaGeneration &&
          _pendingFrames != 0) {
        final delta = _pendingFrames;
        _pendingFrames = 0;
        final target = stepper.step(
          current: _position,
          frames: delta,
          total: _duration,
        );
        if (target == _position) continue;
        await _seek(target, stepTolerance: stepper.frameDuration ~/ 2);
      }
    } finally {
      if (generation == _mediaGeneration) _frameOperation = null;
    }
  }

  /// 时间轴和逐帧共用同一个探测请求。媒体未就绪时允许下次重试。
  Future<void> ensureFrameRate() {
    if (_disposed ||
        _busy ||
        _filePath == null ||
        _frameRate != null ||
        (isLocalAudioOnly && !usingPictureOverride)) {
      return Future<void>.value();
    }
    final generation = _mediaGeneration;
    return _rateProbe ??= _probeFrameRate(generation).whenComplete(() {
      if (_mediaGeneration == generation) _rateProbe = null;
    });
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
    final generation = _mediaGeneration;
    final trackBackend = _backend as EmbeddedSubtitleTrackBackend;
    try {
      await trackBackend.selectEmbeddedSubtitleTrack(id);
      if (_disposed || _mediaGeneration != generation) return;
      _selectedEmbeddedSubtitleTrackId = id;
      _errorText = null;
      // 暂停时切入文字轨，解码器可能只在下一次定位时送出横跨当前帧的台词。
      // 只刷新本地暂停帧，不抢占用户正在进行的跳转，也不重连网络流。
      if (id != null &&
          !isRemote &&
          !_playing &&
          !_completed &&
          !seeking &&
          _duration > Duration.zero &&
          embeddedSubtitleText == '') {
        await _seek(_backendPosition);
        return;
      }
      notifyListeners();
    } on Object catch (error) {
      if (_disposed || _mediaGeneration != generation) return;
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
    var next = _clampPosition(value);
    _backendPosition = next;
    final target = _seekTarget;
    if (target != null) {
      if ((next - target).abs() >
          (_stepTolerance ?? const Duration(milliseconds: 500))) {
        return;
      }
      _seekTarget = null;
      _seekSettlement?.cancel();
    }
    // 暂停音频时，后端可以先确认目标，再报告略早的音频采样点。保留显示与
    // 相对跳转用的基准，避免将 14.999937 秒显示为 00:14。actualPosition 保留原值。
    if (!_playing &&
        _position > Duration.zero &&
        (next - _position).abs() < const Duration(milliseconds: 2) &&
        isLocalAudioOnly &&
        !usingPictureOverride) {
      next = _position;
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
    // 即使时间戳与拖动目标相同，定位确认仍需通知监听者（尤其是暂停时）。
    if (target == null &&
        next > Duration.zero &&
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

  void _onCompleted(bool value) {
    if (_disposed || _filePath == null || value == _completed) return;
    if (value && (_busy || errorText != null)) return;
    _completed = value;
    notifyListeners();
  }

  void _onPlaying(bool value) {
    if (_disposed || _networkFailed) return;
    if (value) _completed = false;
    _playing = value;
    notifyListeners();
  }

  void _onBackendError(String message) {
    if (_disposed || message.trim().isEmpty) return;
    // mpv 可能在 open 返回后才报告失败，原始错误还可能含有签名网址。
    // 换片后丢弃带有旧地址的延迟事件。单轨解码警告不应打断正常播放。
    final source = _pictureOverride ?? _filePath;
    if (message.contains('://') &&
        (source == null || !message.contains(source))) {
      return;
    }
    final error = message.toLowerCase();
    final failedToOpen =
        error.startsWith('failed to open ') ||
        error.contains('failed to recognize file format') ||
        error.contains('no video or audio streams');
    if (isRemote) {
      if (failedToOpen ||
          (_duration == Duration.zero &&
              _backendPosition == Duration.zero &&
              (error.startsWith('tcp:') || error.contains('http error')))) {
        _networkFailed = true;
        _playing = false;
        _completed = false;
        notifyListeners();
      }
      return;
    }
    if (_pictureOverride != null && failedToOpen) {
      _pictureFailed = true;
      // 指令仍在执行时让当前换源流程回退，避免同时打开两次本地音频。
      if (!_busy) unawaited(usePictureOverride(null));
      return;
    }
    // 本地音频的联机画面仍可由播放页重新解析。
    _playbackErrors.add(message);
  }

  /// 叠加或撤销「联机画面」。
  ///
  /// [uri] 为空表示切回本地文件。换源会重置播放器内部状态，所以这里记下位置
  /// 与播放状态，重开后再跳回去——否则用户点一下「联网补画面」进度就归零了。
  ///
  /// 联网失败时退回本地并返回 false。只有本地也无法播放时才写入 [errorText]。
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
    _frameOperation = null;
    _rateProbe = null;
    _pendingFrames = 0;
    _queuedSeek = null;
    _seekTarget = null;
    _seekSettlement?.cancel();
    _backendPosition = Duration.zero;
    _lastPublishedPosition = Duration.zero;
    _errorText = null;
    _position = Duration.zero;
    _duration = Duration.zero;
    _playing = false;
    _completed = false;
    _displayAspectRatio = null;
    _frameRate = null;
    _audioTracks = const {};
    _audioTrackId = null;
    _embeddedSubtitleTracks = const [];
    _selectedEmbeddedSubtitleTrackId = null;
    _pictureOverride = next;
    if (next != null) _pictureFailed = false;
    notifyListeners();

    try {
      if (next != null) {
        try {
          await _backend.open(next);
          if (!_pictureFailed && !_disposed) {
            await _restorePositionAfterSourceChange(resumeAt, wasPlaying);
          }
          if (!_pictureFailed) return !_disposed;
        } on Object {
          _pictureFailed = true;
        }
        _pictureOverride = null;
      }
      if (_disposed) return false;
      await _backend.open(local);
      if (_disposed) return false;
      await _restorePositionAfterSourceChange(resumeAt, wasPlaying);
      return next == null;
    } on Object {
      _errorText = _pictureFailed ? '联网补画面失败，本地文件也无法播放' : '切回本地文件失败，请检查文件能否打开';
      return false;
    } finally {
      _busy = false;
      if (!_disposed) notifyListeners();
    }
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
    _frameDelay?.cancel();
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
