import 'dart:async';
import 'dart:io';

import 'package:vsasr_app/src/audio/audio_decoder.dart';
import 'package:vsasr_app/src/diagnostics/video_transcription_report.dart';

/// 只向播放器交付固定文案。底层错误可能含媒体路径、命令行、网址和模型目录。
enum RecognitionFailure {
  model('模型文件缺失或损坏，请重新准备模型。'),
  engine('识别引擎未能启动，请检查模型或切换模型后重试。'),
  missing('找不到媒体文件，请重新打开原文件。'),
  denied('无法访问文件，请从访达重新打开并允许读取。'),
  disk('可用空间不足，请清理磁盘后重试。'),
  changed('媒体文件已更改，请重新打开后识别。'),
  backup('未能备份当前文稿，已保留原文与译文。请检查可用空间后重试。'),
  noAudio('影片没有可识别的音轨，可以导入字幕文件。'),
  track('无法读取所选音轨，请切换音轨后重试。'),
  noSpeech('没有检测到语音，可调整语言或优化微弱声音。'),
  decode('音轨解码失败，请切换音轨、重新打开影片或导入字幕。'),
  decoder('无法解码这种音频，请换用其他音轨或安装 FFmpeg 后重试。'),
  stalled('识别长时间没有进展，请检查文件后重试。'),
  busy('正在处理另一项识别任务，请稍后重试。'),
  unknown('本机识别未完成，请重试或导入字幕文件。');

  const RecognitionFailure(this.message);
  final String message;

  static RecognitionFailure from(Object error) {
    if (error is RecognitionFailure) return error;
    if (error is VideoTranscriptionStalledException ||
        error is TimeoutException) {
      return stalled;
    }
    final code = error is FileSystemException ? error.osError?.errorCode : null;
    final description = error is AudioDecodeException
        ? error.message
        : error.toString();
    bool matches(String pattern) =>
        RegExp(pattern, caseSensitive: false).hasMatch(description);
    if (matches('模型完整性校验失败|模型不完整|模型文件校验失败|缺少模型文件|模型文件为空')) {
      return model;
    }
    if (code == 28 || matches('磁盘空间不足|no space left')) return disk;
    if (code == 1 ||
        code == 13 ||
        matches('permission denied|operation not permitted|无权访问|没有权限')) {
      return denied;
    }
    if (matches('未找到 FFmpeg|找不到 FFmpeg')) return decoder;
    if (code == 2 || matches('文件不存在|no such file|找不到媒体文件')) return missing;
    if (matches('媒体文件已更改')) return changed;
    if (matches('未能备份当前文稿')) return backup;
    if (matches('没有可识别的音轨|没有音轨|无音轨|matches no streams')) return noAudio;
    if (matches('无法读取音轨|所选音轨|音轨不可用')) return track;
    if (matches('没有检测到语音|没有识别到语音')) return noSpeech;
    if (matches('超时|timeout|没有进展')) return stalled;
    if (matches('当前正在处理另一个文件')) return busy;
    if (error is AudioDecodeException || matches('解码失败|FFmpeg')) return decode;
    if (matches('recognizer|onnxruntime|识别模型未就绪|模型加载失败')) return engine;
    return unknown;
  }
}
