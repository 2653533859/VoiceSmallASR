/// 整段音频的波形峰值，用于「只有声音」媒体的画面占位。
///
/// 复用 ASR 链路上的 [ResumableChunkedAudioDecoder]（16 kHz 单声道），不额外
/// 依赖 ffmpeg：这样 wav 走纯 Dart、其余格式走平台原生解码，与转写用的是
/// 同一套解码能力，不会出现「能转写却画不出波形」的错位。
///
/// 长音频按时间预算截断：波形是装饰，不能为了画它让打开页面卡住半分钟。
library;

import 'dart:math' as math;

import 'package:vsasr_app/src/audio/audio_decoder.dart';

/// 解码器输出的采样率。
const int kPeakSampleRate = 16000;

/// 一个峰值覆盖的采样数：16 kHz 下即 100 毫秒。
const int kPeakWindowSamples = 1600;

/// 默认的解码时间预算。超过就停，波形只画到已经解出来的位置。
const Duration kPeakDecodeBudget = Duration(seconds: 6);

/// 一条波形。
///
/// [values] 每项是 0..1 的幅度，[covered] 是它覆盖到的时长——长音频可能只
/// 解出了前几分钟，界面要按比例把后面留白，而不是把前几分钟拉伸到整条时间轴。
class AudioPeaks {
  const AudioPeaks({required this.values, required this.covered});

  static const AudioPeaks empty = AudioPeaks(
    values: <double>[],
    covered: Duration.zero,
  );

  final List<double> values;
  final Duration covered;

  bool get isEmpty => values.isEmpty;

  /// 按目标宽度重采样成 [count] 个值。
  ///
  /// 目标比原始少时取区间最大值：安静的短促音节不该在缩略图上被平均掉。
  List<double> resample(int count) {
    if (count <= 0) return const <double>[];
    if (values.isEmpty) return List<double>.filled(count, 0);
    if (count >= values.length) {
      return <double>[
        for (int i = 0; i < count; i++)
          values[(i * values.length / count).floor().clamp(
            0,
            values.length - 1,
          )],
      ];
    }
    final List<double> result = List<double>.filled(count, 0);
    for (int i = 0; i < count; i++) {
      final int start = (i * values.length / count).floor();
      final int end = ((i + 1) * values.length / count).ceil().clamp(
        start + 1,
        values.length,
      );
      double peak = 0;
      for (int j = start; j < end; j++) {
        if (values[j] > peak) peak = values[j];
      }
      result[i] = peak;
    }
    return result;
  }
}

/// 把一串 [-1, 1] 的采样切成峰值。抽出来单独测试，不必真的解码文件。
AudioPeaks peaksFromSamples(
  Iterable<double> samples, {
  int window = kPeakWindowSamples,
  int sampleRate = kPeakSampleRate,
}) {
  if (window <= 0) return AudioPeaks.empty;
  final List<double> values = <double>[];
  double current = 0;
  int inWindow = 0;
  int total = 0;
  for (final double sample in samples) {
    total++;
    if (sample.isFinite) {
      final double amplitude = sample.abs().clamp(0.0, 1.0);
      if (amplitude > current) current = amplitude;
    }
    inWindow++;
    if (inWindow == window) {
      values.add(current);
      current = 0;
      inWindow = 0;
    }
  }
  if (inWindow > 0) values.add(current);
  if (values.isEmpty) return AudioPeaks.empty;
  return AudioPeaks(
    values: values,
    covered: Duration(
      milliseconds: (total * 1000 / sampleRate).round(),
    ),
  );
}

/// 解码整段音频并算出峰值。
///
/// 失败不抛给界面：没有波形也该能正常播放、跳转和转写。
Future<AudioPeaks> loadAudioPeaks(
  String path, {
  ResumableChunkedAudioDecoder decoder = const PlatformAudioDecoder(),
  Duration budget = kPeakDecodeBudget,
  int window = kPeakWindowSamples,
  bool Function()? isCancelled,
}) async {
  if (path.trim().isEmpty) return AudioPeaks.empty;
  final Stopwatch clock = Stopwatch()..start();
  final List<double> values = <double>[];
  double current = 0;
  int inWindow = 0;
  int total = 0;

  try {
    await for (final DecodedAudioChunk chunk in decoder.decodeFileChunksFrom(
      path,
      startAt: Duration.zero,
      chunkDuration: const Duration(seconds: 5),
    )) {
      if (isCancelled?.call() ?? false) break;
      for (final double sample in chunk.samples) {
        total++;
        if (sample.isFinite) {
          final double amplitude = sample.abs().clamp(0.0, 1.0);
          if (amplitude > current) current = amplitude;
        }
        inWindow++;
        if (inWindow == window) {
          values.add(current);
          current = 0;
          inWindow = 0;
        }
      }
      if (chunk.isLast) break;
      // 预算用完就收工：已经解出来的部分仍然有用。
      if (clock.elapsed > budget) break;
    }
  } on Object {
    return AudioPeaks.empty;
  }

  if (inWindow > 0) values.add(current);
  if (values.isEmpty) return AudioPeaks.empty;
  return AudioPeaks(
    values: values,
    covered: Duration(
      milliseconds: (total * 1000 / kPeakSampleRate).round(),
    ),
  );
}

/// 最近用过的波形，避免来回切媒体时反复解码同一段音频。
class AudioPeakCache {
  AudioPeakCache({this.capacity = 4});

  final int capacity;
  final Map<String, AudioPeaks> _entries = <String, AudioPeaks>{};

  AudioPeaks? read(String path) => _entries[path];

  void write(String path, AudioPeaks peaks) {
    if (peaks.isEmpty) return;
    _entries.remove(path);
    _entries[path] = peaks;
    while (_entries.length > math.max(1, capacity)) {
      _entries.remove(_entries.keys.first);
    }
  }

  void clear() => _entries.clear();
}

/// 波形横轴上的短标签，例如 `3:07`。
String formatPeakTickLabel(Duration position) {
  final int totalSeconds = position.inSeconds;
  return '${totalSeconds ~/ 60}:${(totalSeconds % 60).toString().padLeft(2, '0')}';
}
