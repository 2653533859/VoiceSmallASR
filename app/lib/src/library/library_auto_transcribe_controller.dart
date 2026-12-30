/// 导入后的自动处理流水线：顺序完成「识别字幕 → 写入影视库字幕轨 →
/// 非中文自动翻译成中文」，供批量导入在后台逐个处理影片。
///
/// 识别与翻译的实际能力都由界面层注入（转写走共享 worker 池的后台任务、
/// 翻译走「翻译」设置里的第三方服务）；本控制器只负责编排、落盘与状态，
/// 不感知具体识别框架与网络实现。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:vsasr_app/src/asr/segment.dart';
import 'package:vsasr_app/src/diagnostics/recognition_failure.dart';
import 'package:vsasr_app/src/download/download_models.dart';
import 'package:vsasr_app/src/library/media_library_item.dart';
import 'package:vsasr_app/src/library/media_library_store.dart';
import 'package:vsasr_app/src/project/batch_translation_cache.dart';
import 'package:vsasr_app/src/subtitles/subtitles.dart';
import 'package:vsasr_app/src/translation/translation_provider.dart';

/// 流水线任务阶段。
enum LibraryAutoPhase { queued, transcribing, translating, completed, failed }

/// 一条导入后的自动处理任务；字段只由 [LibraryAutoTranscribeController] 驱动。
class LibraryAutoTask {
  LibraryAutoTask({
    required this.itemId,
    required this.itemDirectory,
    required this.videoPath,
    required this.title,
    required this.translate,
    this.translationBatch,
  });

  final String itemId;
  final String itemDirectory;
  final String videoPath;
  final String title;

  /// 该条目是否需要在识别后把非中文字幕翻译成中文。
  final bool translate;
  final LibraryTranslationBatch? translationBatch;

  LibraryAutoPhase phase = LibraryAutoPhase.queued;

  /// 0~1；null 表示进度未知（卡片显示不定量进度条）。
  double? progress;

  /// 识别出的口播主语言码；未知为空串。
  String languageCode = '';

  bool originalSaved = false;

  /// 是否产出了中文译文轨。
  bool translated = false;

  /// 跳过翻译等情况的说明；翻译失败时也把原因带在这里（原文轨仍已写入）。
  String? note;

  /// 失败原因（[phase] 为 failed 时非空）。
  String? errorText;

  bool get isTerminal =>
      phase == LibraryAutoPhase.completed || phase == LibraryAutoPhase.failed;
}

/// 后台转写通道。参数与 [TranscribeController.transcribeVideoStream] 对齐，
/// 用函数类型描述以避免资料库层依赖界面层类型。
typedef LibraryAutoTranscribe = Future<TranscriptionResult> Function(
  String path, {
  void Function(TranscriptionResult result)? onUpdate,
  bool Function()? isCancelled,
});

/// 同次导入更换服务或发送范围需重新确认。选择只保留原文后，本批不再请求。
class LibraryTranslationBatch {
  LibraryTranslationBatch(this.fileCount);

  final int fileCount;
  final _decisions = <String, Future<bool>>{};

  bool _declined = false;

  Future<bool> confirm(String scope, Future<bool> Function() ask) async {
    if (_declined) return false;
    final allowed = await _decisions.putIfAbsent(scope, ask);
    if (!allowed) _declined = true;
    return !_declined;
  }
}

/// 自动翻译依赖包：由界面层按当前设置装配（含密钥读取与 provider 创建）。
class LibraryAutoTranslationConfig {
  const LibraryAutoTranslationConfig({
    required this.provider,
    required this.targetLanguage,
    required this.providerScope,
    this.contextWindowSize = 15,
    this.confirmSend,
  });

  final TranslationProvider provider;
  final String targetLanguage;
  final String providerScope;
  final int contextWindowSize;
  final Future<bool> Function(LibraryAutoTask task, int count)? confirmSend;
}

/// 从识别结果推断口播主语言：按段落语言多数决，段落没有语言时退回结果级语言。
/// `auto` 与空串都是「未知」，返回空串。
String detectSpokenLanguage(TranscriptionResult result) {
  final Map<String, int> counts = <String, int>{};
  for (final Segment segment in result.segments) {
    final String code = segment.language.trim().toLowerCase();
    if (code.isEmpty || code == 'auto') continue;
    counts[code] = (counts[code] ?? 0) + 1;
  }
  String best = '';
  int bestCount = 0;
  counts.forEach((String code, int count) {
    if (count > bestCount) {
      best = code;
      bestCount = count;
    }
  });
  if (best.isNotEmpty) return best;
  final String fallback = result.language.trim().toLowerCase();
  return fallback == 'auto' ? '' : fallback;
}

class LibraryAutoTranscribeController extends ChangeNotifier {
  LibraryAutoTranscribeController({
    required this._transcribe,
    required this._prepareTranslation,
    this._manualTranscribe,
    this._cache = const BatchTranslationCache(),
    this._store = const MediaLibraryStore(),
  });

  final LibraryAutoTranscribe _transcribe;

  /// 播放器手动识别用的通道；不注入时与流水线共用 [_transcribe]。
  final LibraryAutoTranscribe? _manualTranscribe;
  final Future<LibraryAutoTranslationConfig?> Function() _prepareTranslation;
  final BatchTranslationCache _cache;
  final MediaLibraryStore _store;

  final List<LibraryAutoTask> _pending = <LibraryAutoTask>[];
  final List<LibraryAutoTask> _tasks = <LibraryAutoTask>[];
  bool _running = false;
  int _manualRunning = 0;
  bool _disposed = false;

  /// 全部任务（含已完成），影视墙按它合并卡片进度。
  List<LibraryAutoTask> get tasks => List<LibraryAutoTask>.unmodifiable(_tasks);

  /// 没有任何排队、正在处理或手动触发中的任务。
  bool get idle => !_running && _pending.isEmpty && _manualRunning == 0;

  /// 查某条目最近一个任务：同一条目可能先后有导入自动识别、手动识别、
  /// 手动翻译多条任务，影视墙要按最新那条显示进度。
  LibraryAutoTask? taskFor(String itemId) {
    for (final LibraryAutoTask task in _tasks.reversed) {
      if (task.itemId == itemId) return task;
    }
    return null;
  }

  /// 入队一条导入后自动识别任务；流水线顺序处理，识别失败不阻塞后续条目。
  void enqueue({
    required String itemId,
    required String itemDirectory,
    required String videoPath,
    required String title,
    bool translate = false,
    LibraryTranslationBatch? translationBatch,
  }) {
    if (_disposed) return;
    final LibraryAutoTask task = LibraryAutoTask(
      itemId: itemId,
      itemDirectory: itemDirectory,
      videoPath: videoPath,
      title: title,
      translate: translate,
      translationBatch: translationBatch,
    );
    _tasks.add(task);
    _pending.add(task);
    notifyListeners();
    unawaited(_pump());
  }

  /// 播放器里手动点「识别字幕」专用：不排在导入队列后面，立刻走手动通道识别
  /// 该条目，完成后把原文字幕轨写进条目（[translate] 默认不翻译）。
  ///
  /// - 该条目还在队列里等着：直接把排队任务拿出来现在跑（沿用它的翻译标记），
  ///   流水线不会再识别一遍；
  /// - 该条目正在后台识别 / 翻译中：不重复启动，返回 null；
  /// - 识别或写入失败：任务进入 failed 终态，异常原样抛给调用方提示。
  ///
  /// 成功返回识别结果与需要提示的说明（如条目已不在影视库），供播放器直接上屏。
  Future<({TranscriptionResult result, String? note})?> transcribeNow({
    required String itemId,
    required String itemDirectory,
    required String videoPath,
    required String title,
    bool translate = false,
    void Function(TranscriptionResult partial)? onUpdate,
    bool Function()? isCancelled,
    Future<bool> Function(TranscriptionResult result)? beforeSave,
  }) async {
    if (_disposed) return null;
    final bool running = _tasks.any(
      (LibraryAutoTask task) =>
          task.itemId == itemId &&
          !task.isTerminal &&
          !_pending.contains(task),
    );
    if (running) return null;
    final int queued = _pending.indexWhere(
      (LibraryAutoTask task) => task.itemId == itemId,
    );
    final LibraryAutoTask task;
    if (queued >= 0) {
      task = _pending.removeAt(queued);
    } else {
      task = LibraryAutoTask(
        itemId: itemId,
        itemDirectory: itemDirectory,
        videoPath: videoPath,
        title: title,
        translate: translate,
      );
      _tasks.add(task);
    }
    task.phase = LibraryAutoPhase.transcribing;
    task.progress = null;
    _manualRunning++;
    notifyListeners();
    try {
      final TranscriptionResult result = await (_manualTranscribe ?? _transcribe)(
        task.videoPath,
        onUpdate: (TranscriptionResult partial) {
          task.languageCode = detectSpokenLanguage(partial);
          onUpdate?.call(partial);
          notifyListeners();
        },
        isCancelled: () => _disposed || (isCancelled?.call() ?? false),
      );
      if (_disposed || (isCancelled?.call() ?? false)) {
        _tasks.remove(task);
        return null;
      }
      final save = beforeSave == null || await beforeSave(result);
      if (_disposed || (isCancelled?.call() ?? false)) {
        _tasks.remove(task);
        return null;
      }
      task.note = save
          ? await _persistAndTranslate(
              task,
              result,
              protectExisting: beforeSave != null,
            )
          : '已保留原有字幕文件';
      task.phase = LibraryAutoPhase.completed;
      task.progress = 1;
      return (result: result, note: task.note);
    } on Object catch (error) {
      if (_disposed || (isCancelled?.call() ?? false)) {
        _tasks.remove(task);
        return null;
      }
      task.phase = LibraryAutoPhase.failed;
      task.errorText = RecognitionFailure.from(error).message;
      task.progress = null;
      rethrow;
    } finally {
      _manualRunning--;
      notifyListeners();
    }
  }

  /// 前台路径（导入后立即打开）专用：识别已由主控制器在播放器里完成，
  /// 这里只把字幕写进条目，并按需翻译成中文。
  Future<({bool ok, bool translated, String? message})> saveRecognized({
    required String itemId,
    required String itemDirectory,
    required String videoPath,
    required String title,
    required TranscriptionResult result,
    void Function(TranscriptionResult translated)? onTranslated,
    bool translate = false,
    LibraryTranslationBatch? translationBatch,
  }) async {
    final LibraryAutoTask task = LibraryAutoTask(
      itemId: itemId,
      itemDirectory: itemDirectory,
      videoPath: videoPath,
      title: title,
      translate: translate,
      translationBatch: translationBatch,
    );
    task.phase = LibraryAutoPhase.transcribing;
    _tasks.add(task);
    notifyListeners();
    try {
      final String? note = await _persistAndTranslate(
        task, result, onTranslated: onTranslated,
      );
      task.phase = LibraryAutoPhase.completed;
      task.note = note;
      task.progress = 1;
      notifyListeners();
      return (ok: true, translated: task.translated, message: note);
    } on Object catch (error) {
      task.phase = LibraryAutoPhase.failed;
      task.errorText = error.toString();
      notifyListeners();
      return (ok: false, translated: false, message: task.errorText);
    }
  }

  /// 手动翻译路径（播放器里点「翻译」）专用：识别与翻译都已在播放器侧完成，
  /// [result] 的段落带着译文，这里只把译文轨写进条目，不再调用翻译服务。
  ///
  /// 一句译文都没有时不写（避免把原文当译文落盘），返回 ok=false 并说明。
  Future<({bool ok, String? message})> saveTranslated({
    required String itemId,
    required String itemDirectory,
    required String videoPath,
    required String title,
    required TranscriptionResult result,
    required String targetLanguage,
  }) async {
    final String target = targetLanguage.trim();
    if (target.isEmpty) return (ok: false, message: '未指定目标语言');
    final bool hasTranslation = result.segments.any(
      (Segment segment) => (segment.translation ?? '').trim().isNotEmpty,
    );
    if (!hasTranslation) return (ok: false, message: '没有可写入的译文');
    final LibraryAutoTask task = LibraryAutoTask(
      itemId: itemId,
      itemDirectory: itemDirectory,
      videoPath: videoPath,
      title: title,
      translate: true,
    );
    try {
      final item = await _readItem(itemDirectory);
      if (item == null) {
        return (ok: false, message: '条目已不在影视库，译文未写入');
      }
      final String language = detectSpokenLanguage(result);
      final translatedFile = _translationFile(item, target);
      final translatedSrt = _translationSrt(result);
      await _writeSubtitleFile(itemDirectory, translatedFile, translatedSrt);
      await _mergeTrack(
        task,
        LibrarySubtitleTrack(
          fileName: translatedFile,
          languageCode: target,
          isOriginal: false,
          origin: LibrarySubtitleOrigin.translated,
          lineCount: _srtCueCount(translatedSrt),
          updatedAt: DateTime.now().toUtc(),
          source: <String, Object?>{
            'spokenLanguage': language,
            'targetLanguage': target,
          },
        ),
      );
      return (ok: true, message: null);
    } on Object catch (error) {
      return (ok: false, message: error.toString());
    }
  }

  @override
  void notifyListeners() {
    if (_disposed) return;
    super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _pending.clear();
    super.dispose();
  }

  /// 顺序泵：一次只处理一个条目，失败的条目跳过、继续下一个。
  Future<void> _pump() async {
    if (_running || _disposed) return;
    _running = true;
    try {
      while (!_disposed && _pending.isNotEmpty) {
        final LibraryAutoTask task = _pending.removeAt(0);
        task.phase = LibraryAutoPhase.transcribing;
        task.progress = null;
        notifyListeners();
        try {
          final TranscriptionResult result = await _transcribe(
            task.videoPath,
            onUpdate: (TranscriptionResult partial) {
              task.languageCode = detectSpokenLanguage(partial);
              notifyListeners();
            },
            isCancelled: () => _disposed,
          );
          task.note = await _persistAndTranslate(task, result);
          task.phase = LibraryAutoPhase.completed;
          task.progress = 1;
        } on Object catch (error) {
          task.phase = LibraryAutoPhase.failed;
          task.errorText = RecognitionFailure.from(error).message;
          task.progress = null;
        }
        notifyListeners();
      }
    } finally {
      _running = false;
      notifyListeners();
    }
  }

  /// 写入原文轨（必需），再按需翻译并写入译文轨；返回需要向用户提示的说明。
  Future<String?> _persistAndTranslate(
    LibraryAutoTask task,
    TranscriptionResult result, {
    bool protectExisting = false,
    void Function(TranscriptionResult translated)? onTranslated,
  }) async {
    final String language = detectSpokenLanguage(result);
    task.languageCode = language;

    final LibraryItem? item = await _readItem(task.itemDirectory);
    if (item == null) {
      return '条目已不在影视库，字幕未写入';
    }

    // 1) 原文字幕轨：`video.<lang>.srt`，来源记为「识别」。
    final String originalCode = language.isEmpty ? 'auto' : language;
    final String originalFile = librarySubtitleFileName(originalCode);
    if (protectExisting &&
        (item.subtitles.isNotEmpty ||
            await File(p.join(task.itemDirectory, originalFile)).exists())) {
      return '已保留原有字幕文件';
    }
    final String originalSrt = renderSubtitleTrack(result.segments);
    await _writeSubtitleFile(task.itemDirectory, originalFile, originalSrt);
    await _mergeTrack(
      task,
      LibrarySubtitleTrack(
        fileName: originalFile,
        languageCode: originalCode,
        isOriginal: true,
        origin: LibrarySubtitleOrigin.recognized,
        lineCount: _srtCueCount(originalSrt),
        updatedAt: DateTime.now().toUtc(),
        source: <String, Object?>{
          'spokenLanguage': originalCode,
          'engine': 'sherpa-onnx SenseVoice-Small',
        },
      ),
    );

    task.originalSaved = true;

    // 2) 翻译：中文（含粤语）与未知语言都不翻译。
    if (!task.translate) return null;
    if (task.translationBatch?._declined == true) {
      return '已跳过翻译，保留本机识别的原文字幕';
    }
    if (language.isEmpty) return '未能识别媒体语言，已跳过自动翻译';
    if (isChineseLanguageCode(language)) return null;

    final LibraryAutoTranslationConfig? config = await _prepareTranslation();
    if (config == null) return '未配置翻译服务，已跳过自动翻译，可在「翻译」设置中开启';

    try {
      task.phase = LibraryAutoPhase.translating;
      task.progress = 0;
      notifyListeners();

      // 命中批量翻译缓存就直接复用，不重复调用第三方服务。
      final TranscriptionResult? cached = await _cache.read(
        mediaPath: task.videoPath,
        source: result,
        targetLanguage: config.targetLanguage,
        providerScope: config.providerScope,
      );
      late final TranscriptionResult translated;
      if (cached != null) {
        translated = cached;
      } else {
        final ask = config.confirmSend;
        final count = result.segments.where((s) =>
            s.text.trim().isNotEmpty && (s.translation?.trim().isEmpty ?? true)).length;
        if (_disposed || count == 0) return null;
        final allowed = ask == null || await ask(task, count);
        if (!allowed || _disposed) {
          return '已跳过翻译，保留本机识别的原文字幕';
        }
        translated = await translateResult(
          result,
          config.provider,
          to: config.targetLanguage,
          skipTranslated: true,
          contextWindowSize: config.contextWindowSize,
          isCancelled: () => _disposed,
          onProgress: (int done, int total) {
            if (_disposed || task.phase != LibraryAutoPhase.translating) return;
            task.progress = total > 0 ? done / total : null;
            notifyListeners();
          },
        );
        await _cache.write(
          mediaPath: task.videoPath,
          translated: translated,
          targetLanguage: config.targetLanguage,
          providerScope: config.providerScope,
        );
      }

      final translatedFile = _translationFile(
        item,
        config.targetLanguage,
        originalFile,
      );
      final translatedSrt = _translationSrt(translated);
      await _writeSubtitleFile(
        task.itemDirectory,
        translatedFile,
        translatedSrt,
      );
      await _mergeTrack(
        task,
        LibrarySubtitleTrack(
          fileName: translatedFile,
          languageCode: config.targetLanguage,
          isOriginal: false,
          origin: LibrarySubtitleOrigin.translated,
          lineCount: _srtCueCount(translatedSrt),
          updatedAt: DateTime.now().toUtc(),
          source: <String, Object?>{
            'spokenLanguage': language,
            'targetLanguage': config.targetLanguage,
          },
        ),
      );
      task.translated = true;
      task.progress = 1;
      onTranslated?.call(translated);
      return null;
    } on Object {
      // 翻译失败不回滚已写入的原文字幕，只记说明。
      return '原文字幕已保存，自动翻译失败，可在文稿中重试';
    } finally {
      final TranslationProvider provider = config.provider;
      if (provider is ClosableTranslationProvider) provider.close();
    }
  }

  /// 读取条目目录里当前的 item.json；缺失或损坏都返回 null（不覆盖写）。
  Future<LibraryItem?> _readItem(String itemDirectory) async {
    try {
      final File file = File(p.join(itemDirectory, 'item.json'));
      if (!await file.exists()) return null;
      return LibraryItem.fromJson(jsonDecode(await file.readAsString()));
    } on Object {
      return null;
    }
  }

  // 手动和自动翻译都需保留原轨，包括刚写入尚未重新加载的原文。
  String _translationFile(
    LibraryItem item,
    String target, [
    String? newOriginal,
  ]) {
    final originals = {
      if (newOriginal != null) newOriginal.toLowerCase(),
      for (final track in item.subtitles)
        if (track.isOriginal) track.fileName.toLowerCase(),
    };
    var fileName = librarySubtitleFileName(target);
    if (p.basename(fileName) != fileName) {
      throw const FormatException('译轨语言代码无效');
    }
    while (originals.contains(fileName.toLowerCase())) {
      fileName = '${p.withoutExtension(fileName)}.translated.srt';
    }
    return fileName;
  }

  String _translationSrt(TranscriptionResult result) => renderSubtitleTrack(
    result.segments
        .where((s) => s.translation?.trim().isNotEmpty ?? false)
        .map((s) => s.copyWith(text: s.translation)),
  );

  Future<void> _writeSubtitleFile(
    String itemDirectory,
    String fileName,
    String content,
  ) async {
    final File file = File(p.join(itemDirectory, fileName));
    await file.create(recursive: true);
    await file.writeAsString(content, flush: true);
  }

  /// 把一条字幕轨并进 item.json：同文件名替换，其余（片段、播放进度等）原样保留。
  Future<void> _mergeTrack(
    LibraryAutoTask task,
    LibrarySubtitleTrack track,
  ) async {
    final LibraryItem? item = await _readItem(task.itemDirectory);
    if (item == null) return;
    final List<LibrarySubtitleTrack> tracks = <LibrarySubtitleTrack>[
      ...item.subtitles.where(
        (LibrarySubtitleTrack existing) => existing.fileName != track.fileName,
      ),
      track,
    ];
    await _store.saveItemAt(task.itemDirectory, item.copyWith(subtitles: tracks));
  }

  /// SRT 块数（条目扫描端也用同样口径统计字幕行数）。
  int _srtCueCount(String srt) => srt
      .split(RegExp(r'\n\s*\n'))
      .where((String block) => block.trim().isNotEmpty)
      .length;
}
