/// 工作室仅解码当前可见区间。缩放、平移或换片时丢弃过期结果。
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:vsasr_app/src/audio/audio_decoder.dart';
import 'package:vsasr_app/src/audio/waveform.dart';
import 'package:vsasr_app/src/player/frame_extractor.dart';

class StudioMediaWindow extends ChangeNotifier {
  static const tileCount = 12;
  (String?, double, double, bool, int?)? _request;
  int _generation = 0;
  Timer? _debounce;
  final _frames = StudioFrameDecoder();
  WaveformData? waveform;
  Uint8List? strip;
  bool loading = false;

  void show(
    String? path,
    double start,
    double span, {
    required bool video,
    AudioStreamSelection? audioTrack = const AudioStreamSelection(),
  }) {
    final audio = Platform.isMacOS ? audioTrack : const AudioStreamSelection();
    final request = (path, start, span, video, audio?.index);
    if (_request == request) return;
    _cancel();
    _request = request;
    waveform = null;
    strip = null;
    // 长片全览复用已有缓存，不为整部影片启动新的解码。
    loading = path != null && span > 0 && span <= 120;
    if (!loading || path == null) return;
    final generation = _generation;
    bool stale() => _generation != generation;
    _debounce = Timer(const Duration(milliseconds: 160), () async {
      try {
        if (!await File(path).exists() || stale()) return;
        await Future.wait([
          if (audio != null) _loadAudio(path, start, span, audio, stale),
          if (video) _loadFrames(path, start, span, stale),
        ]);
      } on Object {
        // 无法解码的轨道不影响已有缓存、定位或回放。
      } finally {
        if (!stale()) {
          loading = false;
          notifyListeners();
        }
      }
    });
  }

  Future<void> _loadAudio(
    String path,
    double start,
    double span,
    AudioStreamSelection audio,
    bool Function() stale,
  ) async {
    final data = await loadWaveform(
      path: path,
      decoder: PlatformAudioDecoder(audioTrack: audio),
      start: start,
      duration: span,
      bins: 1200,
      isCancelled: stale,
    );
    if (!stale() && data.decodedSeconds > 0) {
      waveform = data;
      notifyListeners();
    }
  }

  Future<void> _loadFrames(
    String path,
    double start,
    double span,
    bool Function() stale,
  ) async {
    final bytes = await _frames.extract(path, start, span: span);
    if (!stale() && bytes != null) {
      strip = bytes;
      notifyListeners();
    }
  }

  void _cancel() {
    _generation++;
    _request = null;
    _debounce?.cancel();
    _frames.cancel();
  }

  @override
  void dispose() {
    _cancel();
    super.dispose();
  }
}

/// 单张定点预览和整排缩略图共用解码参数，各自只保留最后一次请求。
class StudioFrameDecoder {
  Process? _process;
  int _generation = 0;

  Future<Uint8List?> extract(String path, double start, {double? span}) async {
    cancel();
    final generation = _generation;
    bool stale() => generation != _generation;
    const count = StudioMediaWindow.tileCount;
    final executable = resolveFfmpegExecutable(
      environment: Platform.environment['VSASR_FFMPEG_PATH'],
      exists: (path) => File(path).existsSync(),
    );
    // 一次快速定位，合成一张小图。直接打开的文件不需要建库或落盘。
    final job = await Process.start(executable, [
      '-nostdin',
      '-loglevel',
      'error',
      '-ss',
      start.toStringAsFixed(6),
      if (span != null) ...['-t', span.toStringAsFixed(6)],
      '-threads',
      '2',
      '-i',
      path,
      '-an',
      '-sn',
      '-vf',
      span == null
          ? 'scale=320:180:force_original_aspect_ratio=decrease,pad=320:180:(ow-iw)/2:(oh-ih)/2'
          : 'fps=fps=$count/${span.toStringAsFixed(6)}:start_time=0:round=up,'
                'scale=144:80:force_original_aspect_ratio=decrease,'
                'pad=144:80:(ow-iw)/2:(oh-ih)/2,tile=${count}x1',
      '-frames:v',
      '1',
      '-threads',
      '1',
      '-q:v',
      '5',
      '-f',
      'image2pipe',
      '-vcodec',
      'mjpeg',
      'pipe:1',
    ]);
    unawaited(job.stderr.drain<void>());
    if (stale()) {
      job.kill();
      await job.stdout.drain<void>();
      return null;
    }
    _process = job;
    final timeout = Timer(const Duration(seconds: 6), () => job.kill());
    try {
      final bytes = BytesBuilder(copy: false);
      await job.stdout.forEach(bytes.add);
      if (await job.exitCode == 0 && !stale() && bytes.isNotEmpty) {
        return bytes.takeBytes();
      }
      return null;
    } finally {
      timeout.cancel();
      if (_process == job) _process = null;
    }
  }

  void cancel() {
    _generation++;
    _process?.kill();
    _process = null;
  }
}
