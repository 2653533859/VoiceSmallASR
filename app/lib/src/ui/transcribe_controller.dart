/// 主界面的状态机：模型准备 → 选文件 → 解码 → 识别 → 导出。
///
/// 界面层只读这里的字段、只调这里的方法，不直接碰引擎、解码器与 isolate。
/// 所有外部依赖都能替换（解码器、模型目录、isolate 内的转写器工厂），
/// 因此整条链路可以在 `flutter test` 里跑通而不加载任何原生库。
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:vsasr_app/src/asr/asr_config.dart';
import 'package:vsasr_app/src/asr/asr_engine.dart';
import 'package:vsasr_app/src/asr/model_manager.dart';
import 'package:vsasr_app/src/asr/asr_models.dart';
import 'package:vsasr_app/src/asr/asr_runtime.dart';
import 'package:vsasr_app/src/asr/segment.dart';
import 'package:vsasr_app/src/asr/speaker_diarization.dart';
import 'package:vsasr_app/src/asr/speaker_diarization_model_manager.dart';
import 'package:vsasr_app/src/asr/streaming_transcriber.dart';
import 'package:vsasr_app/src/asr/transcription_worker.dart';
import 'package:vsasr_app/src/asr/transcription_worker_pool.dart';
import 'package:vsasr_app/src/audio/audio_decoder.dart';
import 'package:vsasr_app/src/diagnostics/performance_report.dart';
import 'package:vsasr_app/src/diagnostics/telemetry.dart';
import 'package:vsasr_app/src/diagnostics/video_transcription_report.dart';
import 'package:vsasr_app/src/project/project_file.dart';
import 'package:vsasr_app/src/subtitles/subtitles.dart';
import 'package:vsasr_app/src/translation/translation_provider.dart';
import 'package:vsasr_app/src/ui/subtitle_labels.dart';
import 'package:vsasr_app/src/ui/transcription_task_scheduler.dart';

/// 当前正在做什么。
enum JobStage {
  /// 空闲：没有任务在跑。
  idle,

  /// 正在检查模型是否就绪。
  checkingModel,

  /// 正在下载/解压模型，或正在加载模型到内存。
  preparingModel,

  /// 正在解码音频（wav 纯 Dart / 其余走原生）。
  decoding,

  /// 正在识别。
  transcribing,

  /// 正在翻译当前识别结果。
  translating,

  /// 正在进行离线说话人分离并把标签映射到字幕。
  diarizing,

  /// 正在删除或刷新模型缓存。
  managingModel,
}

typedef VideoTranscriptionUpdate = void Function(TranscriptionResult result);
typedef VideoTranscriptionDiagnosticsCallback = void Function(
  VideoTranscriptionReport report,
);

/// 主界面状态。
class TranscribeController extends ChangeNotifier {
  TranscribeController({
    AudioDecoder? decoder,
    ModelManager? models,
    this.launch = launchWorkerIsolate,
    AsrConfig? config,
    bool offlineMode = false,
    SpeakerDiarizationModelManager? speakerModels,
    SpeakerDiarizationRunner? diarize,
    TranscriptionTaskScheduler? scheduler,
    TranscriptionWorkerPool? workerPool,
    this.telemetry,
  }) : _decoder = decoder ?? const PlatformAudioDecoder(),
       _models = models ?? ModelManager(),
       _speakerModels = speakerModels ?? SpeakerDiarizationModelManager(),
       _diarize = diarize ?? runOfflineSpeakerDiarization,
       _config = config ?? AsrConfig(),
       _scheduler = scheduler ?? TranscriptionTaskScheduler(),
       _ownsPool = workerPool == null,
       _offlineMode = false {
    _offlineMode = offlineMode;
    _pool =
        workerPool ??
        TranscriptionWorkerPool(
          maxWorkers: _scheduler.capacity,
          launch: launch,
        );
  }

  final AudioDecoder _decoder;
  final ModelManager _models;

  /// 当前使用的音频解码器；装配子控制器（文件夹批量 / 导入自动识别）时透传，
  /// 保证测试注入的替身解码器同样生效。
  AudioDecoder get decoder => _decoder;
  final SpeakerDiarizationModelManager _speakerModels;
  final SpeakerDiarizationRunner _diarize;
  final TranscriptionTaskScheduler _scheduler;

  /// 可选上报。默认关闭时是空操作；留空表示这个实例不参与上报（测试常见）。
  final TelemetryReporter? telemetry;

  /// 怎么起转写器。默认后台 isolate；测试可注入进程内替身。
  final TranscriberLauncher launch;

  AsrConfig _config;
  bool _offlineMode;

  /// 识别 Isolate 池，支持并发。
  late final TranscriptionWorkerPool _pool;
  final bool _ownsPool;

  /// 正在清空 worker 池时，新任务必须等待其结束，避免新旧模型同时驻留。
  Future<void>? _clearingWorkers;

  bool _disposed = false;

  JobStage _stage = JobStage.idle;
  bool _modelReady = false;
  int _modelBytes = 0;
  String _statusText = '';
  double? _progress;
  String? _errorText;
  String? _filePath;
  TranscriptionResult? _result;
  Duration? _elapsed;
  PerformanceReport? _performanceReport;
  VideoTranscriptionReport? _videoTranscriptionReport;
  int _projectRevision = 0;
  int _cancelGeneration = 0;
  int _activeFileTasks = 0;

  /// 当前阶段。
  JobStage get stage => _stage;

  /// 模型是否已在本地就绪。
  bool get modelReady => _modelReady;

  /// 模型目录当前占用的磁盘空间。
  int get modelBytes => _modelBytes;
  /// 当前选中的识别模型。
  AsrModelOption get currentModel => asrModelById(_config.modelId);

  /// 指定模型是否已在本地就绪。设置页用它逐项显示状态，不影响当前配置。
  Future<bool> isModelReady(AsrModelOption option) async =>
      _models.isReady(option: option);

  ModelInspection? inspectionFor(AsrModelOption option) =>
      _models.inspectionFor(option);
  ModelInspection? get currentInspection => inspectionFor(currentModel);

  String get modelStatus {
    if (_stage == JobStage.checkingModel) return '检查中…';
    if (_activeFileTasks > 0 || _scheduler.active != null ||
        _stage == JobStage.decoding ||
        _stage == JobStage.transcribing) {
      return '使用中';
    }
    if (_modelReady) return '已就绪';
    return currentInspection?.status ?? '未就绪';
  }

  Future<String> modelDirectory() => _models.resolveRoot();

  /// 是否禁止自动联网下载模型。
  bool get offlineMode => _offlineMode;

  /// 下载源会返回文件名、临时路径甚至堆栈。仅在模型界面展示可执行的提示。
  String? get modelError {
    final error = _errorText;
    if (error == null || !_statusText.startsWith('模型')) return null;
    if (error.contains('空间') || error.contains('No space left')) {
      return '磁盘空间不足，请腾出空间后重试。';
    }
    if (error.contains('校验') || error.contains('解压') || _statusText == '模型检查失败') {
      return '模型文件缺失或损坏，请重新扫描或修复。';
    }
    if (error.contains('下载') || error.contains('网络') ||
        error.contains('SocketException') || error.contains('Timeout')) {
      return '模型下载中断，请检查网络后重试。';
    }
    return '模型未能准备完成，请重试或切换模型。';
  }

  String get modelProgressLabel {
    if (_statusText.contains('解压')) return '正在解压模型…';
    if (_statusText.contains('镜像')) return '正在尝试备用下载源…';
    if (_statusText.contains('下载')) {
      final fraction = _progress;
      return fraction == null
          ? '正在下载模型…'
          : '正在下载模型  ${(fraction.clamp(0, 1) * 100).round()}%';
    }
    return _statusText;
  }

  /// 面向用户的一行状态说明（下载进度、识别进度等）。
  String get statusText => _statusText;

  /// 0~1 的进度；为 null 表示进度未知（应显示不确定进度条）。
  double? get progress => _progress;

  /// 仅在模型接收完整个音频块后前进，不能用解码位置或最后一句的时间估算。
  Duration get processedAudio => _processedAudio;
  Duration _processedAudio = Duration.zero;

  /// 最近一次错误，已是可直接展示的中文文案。
  String? get errorText => _errorText;

  /// 当前音频文件路径。
  String? get filePath => _filePath;

  /// 最近一次识别结果。
  TranscriptionResult? get result => _result;

  /// 仅未持久化的编辑递增。载入项目、恢复草稿和播放已有字幕不产生新编辑。
  int get projectRevision => _projectRevision;

  /// 当前结果的可持久化项目快照。
  VsasrProject get projectSnapshot {
    final TranscriptionResult? current = _result;
    if (current == null) throw StateError('还没有可保存的识别结果');
    return VsasrProject(mediaPath: _filePath, config: _config, result: current);
  }

  /// 从项目文件恢复当前字幕和识别配置；媒体文件仍由调用方按路径重新打开。
  ///
  /// 若正在跑的是字幕识别（解码/转写），先让它在下一个检查点退出并等它
  /// 收尾再打开：用户在影视墙上打开新条目是最新意图，不该被后台识别挡住。
  /// 其它忙状态（模型检查/准备/管理）不打断，仍直接拒绝。
  Future<void> loadProject(VsasrProject project) async {
    if (busy) {
      final bool recognizing =
          _stage == JobStage.decoding || _stage == JobStage.transcribing;
      if (!recognizing) throw StateError('识别进行中，暂时不能打开项目');
      // 只递增取消代次让在跑任务自行退出，不动共享 worker 池 —— 池里还
      // 挂着导入流水线的后台任务。
      _cancelGeneration++;
      _progress = null;
      _errorText = null;
      notifyListeners();
      // 分块文件任务在块边界、视频流在 100ms 级检查点退出；留上限兜底。
      for (int attempt = 0; busy && attempt < 100; attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      if (busy) throw StateError('识别进行中，暂时不能打开项目');
    }
    // 配置切换和结果替换必须作为一个快照提交，避免首页在旧结果上先自动保存
    // 新配置，随后才收到本项目的字幕结果。
    await applyConfig(project.config, markProjectChange: false);
    _filePath = project.mediaPath;
    _result = project.result;
    _elapsed = null;
    _performanceReport = null;
    _progress = null;
    _errorText = null;
    _statusText = '项目已打开：${project.result.subtitleCount}';
    notifyListeners();
  }

  /// 只替换项目引用的媒体文件，不重新识别已有字幕。
  void relocateMedia(String path) {
    if (busy) throw StateError('识别进行中，暂时不能更换媒体文件');
    final String value = path.trim();
    if (value.isEmpty) throw ArgumentError('媒体文件路径不能为空');
    _filePath = value;
    _performanceReport = null;
    _errorText = null;
    _statusText = '媒体文件已重新定位';
    _markProjectChanged();
    notifyListeners();
  }

  /// 接收外部导入的带时间轴字幕；可选地把当前项目绑定到指定媒体。
  /// [statusText] 用于后台识别结果上屏时替换默认的「字幕已导入」文案。
  /// 播放文件已有的字幕、读取缓存时将 [markProjectChange] 设为 false。
  void applyImportedResult(
    TranscriptionResult imported, {
    String? mediaPath,
    String? statusText,
    bool markProjectChange = true,
  }) {
    if (busy) throw StateError('识别进行中，暂时不能导入字幕');
    ensureValidSubtitleTimeline(imported.segments, duration: imported.duration);
    if (mediaPath != null) {
      final String value = mediaPath.trim();
      if (value.isEmpty) throw ArgumentError('媒体文件路径不能为空');
      _filePath = value;
    }
    _result = imported;
    _elapsed = null;
    _performanceReport = null;
    _progress = null;
    _errorText = null;
    _statusText = statusText ?? '字幕已导入：${imported.subtitleCount}';
    if (markProjectChange) _markProjectChanged();
    notifyListeners();
  }

  /// 接收字幕校对页保存后的结果。
  ///
  /// 校对页只在空闲时打开；这里仍做一次时间轴校验，避免其他调用方绕过编辑器
  /// 把重叠或倒序字幕写回主界面。
  void applyEditedResult(TranscriptionResult edited) {
    if (busy) throw StateError('识别进行中，暂时不能应用字幕修改');
    ensureValidSubtitleTimeline(edited.segments, duration: edited.duration);
    _result = edited;
    _statusText = '字幕已更新';
    _errorText = null;
    _markProjectChanged();
    notifyListeners();
  }

  /// 清理当前转写结果并返回空闲状态（例如从播放器返回影视库）。
  void clearResult({bool keepMedia = false}) {
    if (!keepMedia) _filePath = null;
    _result = null;
    _elapsed = null;
    _performanceReport = null;
    _statusText = '';
    _errorText = null;
    _progress = null;
    _stage = JobStage.idle;
    notifyListeners();
  }

  /// 最近一次识别耗时。
  Duration? get elapsed => _elapsed;

  /// 最近一次成功文件转写的详细性能诊断；导入/打开项目不会伪造该报告。
  PerformanceReport? get performanceReport => _performanceReport;

  /// 视频流式转写最近一次运行的诊断指标。
  VideoTranscriptionReport? get videoTranscriptionReport =>
      _videoTranscriptionReport;

  /// 文件转写、实时字幕和视频预缓存共享的任务调度器。
  TranscriptionTaskScheduler get scheduler => _scheduler;

  /// 供同一应用内的后台控制器复用已加载的模型，避免重复占用内存。
  TranscriptionWorkerPool get workerPool => _pool;

  /// 识别语言（`auto`/`zh`/`en`/`ja`/`ko`/`yue`）。
  String get language => _config.language;

  /// 当前完整识别配置，设置页用它初始化表单。
  AsrConfig get config => _config;

  /// 有任务在跑时界面应禁用按钮。
  bool get busy => _stage != JobStage.idle || _activeFileTasks > 0;

  /// 界面已经销毁后仍会有异步任务收尾（下载几十秒、识别几分钟），
  /// 那时通知监听者会抛 "used after being disposed"，因此统一在这里拦掉。
  @override
  void notifyListeners() {
    if (_disposed) return;
    super.notifyListeners();
  }

  /// 设置重开、从 Finder 返回或正在准备识别时，重新读取本机状态。
  /// 只同步模型信息，不能覆盖正在播放的项目或其它任务的错误提示。
  Future<void> scanLocalModel({bool verify = false}) async {
    if (busy || _scheduler.active != null || _disposed) return;
    final model = currentModel;
    try {
      final scan = await _models.inspect(option: model, verify: verify);
      if (_disposed || busy || _scheduler.active != null || currentModel.id != model.id) return;
      _modelReady = scan.ready;
      _modelBytes = scan.bytes;
      if (scan.ready && modelError != null) {
        _errorText = null;
        _statusText = '模型就绪';
      } else if (!scan.ready && _statusText == '模型文件校验通过') {
        _statusText = scan.status;
      }
      notifyListeners();
    } on FileSystemException {
      // 暂时无法读取目录时仍可操作播放器，手动扫描会给出原因。
    }
  }

  /// 启动时只检查所需文件，用户主动检查时再读取并校验内容。
  Future<void> refreshModel({bool verify = false}) async {
    if (busy || _scheduler.active != null || _disposed) return;
    final model = currentModel;
    _stage = JobStage.checkingModel;
    _errorText = null;
    notifyListeners();
    try {
      final scan = await _models.inspect(option: model, verify: verify);
      _modelReady = scan.ready;
      _modelBytes = scan.bytes;
      if (!_modelReady && _ownsPool) await _clearWorkers();
      if (verify && scan.damaged.isNotEmpty) {
        _statusText = '模型检查失败';
        _errorText = '检查模型失败：${scan.detail.isEmpty ? scan.status : scan.detail}';
      } else {
        _statusText = !_modelReady
            ? scan.uninstalled ? '首次使用需要下载模型' : scan.detail
            : verify ? '模型文件校验通过' : '模型就绪';
      }
    } on Object catch (error) {
      _modelReady = false;
      _modelBytes = 0;
      _statusText = '模型检查失败';
      _errorText = '检查模型失败：$error';
      if (_ownsPool) await _clearWorkers();
    } finally {
      _stage = JobStage.idle;
      notifyListeners();
    }
  }

  /// 准备模型与识别 isolate：缺模型就下载，然后把模型加载进 isolate 池。
  ///
  /// 重复调用是安全的（已就绪时直接返回）。
  Future<void> prepare({bool? allowDownload}) async {
    if (busy) return;
    final int generation = _cancelGeneration;
    _stage = JobStage.preparingModel;
    _errorText = null;
    _progress = null;
    _statusText = _modelReady ? '正在加载模型…' : '正在准备模型…';
    notifyListeners();
    try {
      await _clearingWorkers;
      if (!_modelReady && _ownsPool) await _clearWorkers();
      if (_disposed || generation != _cancelGeneration) return;
      final Transcriber worker = await _pool.acquire(
        config: _config,
        allowDownload: allowDownload ?? !_offlineMode,
        onModelProgress: _onModelProgress,
      );
      if (_disposed || generation != _cancelGeneration) {
        _pool.release(worker);
        return;
      }
      _pool.release(worker);
      _modelReady = true;
      await _syncPreparedModel();
      _statusText = '模型就绪';
      _progress = null;
    } on Object catch (error) {
      if (_disposed || generation != _cancelGeneration) return;
      _errorText = _humanize(error);
      await _syncPreparedModel(failed: true);
      _statusText = '模型准备失败';
      _progress = null;
    } finally {
      _stage = JobStage.idle;
      notifyListeners();
    }
  }

  /// 拿到已加载模型的转写器；还没准备好就先准备一次。
  ///
  /// 注意：获取到的 worker 用完必须通过 [releaseWorker] 释放。
  Future<Transcriber?> acquireWorker({bool? allowDownload}) async {
    await _clearingWorkers;
    return _pool.acquire(
      config: _config,
      allowDownload: allowDownload ?? !_offlineMode,
      onModelProgress: _onModelProgress,
    );
  }

  /// 释放从 [acquireWorker] 借用的转写器回池中。
  void releaseWorker(Transcriber worker) {
    _pool.release(worker);
  }

  /// 异常或无法结束的会话不能交给下一个任务复用。
  Future<void> discardWorker(Transcriber worker) => _pool.discard(worker);

  Future<void> _clearWorkers() {
    final Future<void>? clearing = _clearingWorkers;
    if (clearing != null) return clearing;

    final Future<void> pending = _pool.clear();
    _clearingWorkers = pending;
    return pending.whenComplete(() {
      if (identical(_clearingWorkers, pending)) _clearingWorkers = null;
    });
  }
  /// 切换识别模型。
  ///
  /// 模型不同就必须丢弃已加载的 worker —— [applyConfig] 会清池，下一次识别
  /// 按新模型重新加载。新模型没下载过也不会失败，识别时按需下载。
  Future<void> selectModel(AsrModelOption option) =>
      applyConfig(_config.copyWith(modelId: option.id));


  /// 设置页的显式下载操作，即使开启离线模式也允许用户主动触发。
  ///
  /// 下载当前选中的模型时会顺带把它加载进 worker 池（走 [prepare]）；
  /// 下载其它模型只落盘文件，不动已经在跑的识别器。
  Future<void> downloadModel({AsrModelOption? option}) async {
    final AsrModelOption target = option ?? currentModel;
    if (target.id == _config.modelId) {
      await prepare(allowDownload: true);
      return;
    }
    if (busy) return;
    _stage = JobStage.managingModel;
    _errorText = null;
    _progress = null;
    _statusText = '正在下载 ${target.label}…';
    notifyListeners();
    try {
      await _models.ensure(option: target, progress: _onModelProgress);
      await _syncPreparedModel(refreshReady: true);
      _statusText = '${target.label} 已下载';
    } on Object catch (error) {
      _errorText = _humanize(error);
      _statusText = '模型下载失败 · ${target.label}';
    } finally {
      _progress = null;
      _stage = JobStage.idle;
      notifyListeners();
    }
  }

  /// 切换自动下载策略。已加载的模型继续可用，下一次自动准备时生效。
  void setOfflineMode(bool enabled) {
    if (_offlineMode == enabled || busy) return;
    _offlineMode = enabled;
    notifyListeners();
  }

  /// 清空所有 worker 后删除模型缓存。[option] 为空表示清理整个模型目录（含 VAD）。
  ///
  /// 删的是当前在用模型时必须先清空 worker，否则原生侧还持有已删除的文件。
  Future<void> deleteModel({AsrModelOption? option}) async {
    if (busy) return;
    final AsrModelOption? target = option;
    final bool inUse = target == null || target.id == _config.modelId;
    _stage = JobStage.managingModel;
    _errorText = null;
    _statusText = target == null ? '正在删除模型…' : '正在删除 ${target.label}…';
    notifyListeners();
    try {
      if (inUse) {
        await _clearWorkers();
        _modelReady = false;
        _modelBytes = 0;
      }
      if (target == null) {
        await _models.deleteAll();
      } else {
        await _models.deleteModel(target);
      }
      await _models.inspect(option: target ?? currentModel);
      _statusText = target == null ? '模型已删除' : '${target.label} 已删除';
    } on Object catch (error) {
      _errorText = _humanize(error);
      _statusText = '删除模型失败';
    } finally {
      _stage = JobStage.idle;
      notifyListeners();
    }
  }

  void _onModelProgress(String stage, int done, int total) {
    _statusText = stage;
    _progress = total > 0 ? done / total : null;
    notifyListeners();
  }

  Future<void> _syncPreparedModel({bool failed = false, bool refreshReady = false}) async {
    try {
      final model = currentModel;
      final scan = await _models.inspect(
        option: model,
        verify: failed && (_errorText?.contains('校验') ?? false),
      );
      if (_disposed || model.id != currentModel.id) return;
      _modelBytes = scan.bytes;
      if (failed || refreshReady) _modelReady = scan.ready;
    } on Object {
      // 占用空间只是展示信息，统计失败不应让已就绪的模型变成不可用。
    }
  }

  /// 应用完整识别配置。
  ///
  /// 识别器创建时会固定语言、线程数、ITN 与 VAD 参数，因此已有 worker
  /// 必须安全关闭，下一次识别/录音再按新配置加载。正在做文件任务时不改配置，
  /// 避免一条音频前后使用两套模型参数。
  Future<void> applyConfig(
    AsrConfig config, {
    bool markProjectChange = true,
  }) async {
    if (busy || _sameConfig(_config, config)) return;
    final modelChanged = _config.modelId != config.modelId;
    _config = config;
    if (modelChanged) {
      _modelReady = false;
      _modelBytes = 0;
    }
    _performanceReport = null;
    if (markProjectChange && _result?.isEmpty == false) _markProjectChanged();
    notifyListeners();
    if (_ownsPool) await _clearWorkers();
    if (modelChanged && !_disposed && _ownsPool && !busy) await refreshModel();
  }

  /// 改识别语言。池模式下下一次识别将按需启动新语言的 worker。
  Future<void> setLanguage(String language) =>
      applyConfig(_config.copyWith(language: language));

  /// 仅生成选区预览，不改变当前字幕或全局识别配置。
  Future<List<Segment>> previewRange({
    required double start,
    required double end,
    required AsrConfig config,
    bool Function()? isCancelled,
    double? mediaDuration,
    String? mediaPath,
    AudioStreamSelection audioTrack = const AudioStreamSelection(),
  }) async {
    final double limit = mediaDuration ?? _result?.duration ?? 0;
    final path = mediaPath ?? _filePath;
    if (_disposed || busy || path == null) throw StateError('当前无法重新识别');
    if (!start.isFinite ||
        !end.isFinite ||
        start < 0 ||
        end <= start ||
        !limit.isFinite ||
        limit <= 0 ||
        end > limit ||
        end - start > 120) {
      throw ArgumentError('请选择媒体内不超过 120 秒的范围');
    }
    final decoder = audioTrack.bind(_decoder);
    if (decoder is! ResumableChunkedAudioDecoder) {
      throw StateError('当前解码器不支持选区解码');
    }
    final generation = _cancelGeneration;
    void checkCancelled() {
      if (_disposed ||
          generation != _cancelGeneration ||
          (isCancelled?.call() ?? false)) {
        throw StateError('选区识别已取消');
      }
    }

    _activeFileTasks++;
    notifyListeners();
    TranscriptionTaskLease? lease;
    Transcriber? worker;
    try {
      lease = await _scheduler.acquire(
        priority: TranscriptionTaskPriority.userTask,
        label: '选区重新识别',
      );
      checkCancelled();
      // 与原生解码毫秒精度一致，随后裁去首尾多余采样。
      final int startMs = (start * 1000).floor();
      int skip = (start * kSampleRate).round() - startMs * 16;
      final int count = ((end - start) * kSampleRate).floor();
      final audio = Float32List(count);
      int written = 0;
      await for (final chunk
          in (decoder as ResumableChunkedAudioDecoder).decodeFileChunksFrom(
            path,
            startAt: Duration(milliseconds: startMs),
            chunkDuration: const Duration(seconds: 2),
          )) {
        checkCancelled();
        final int from = skip.clamp(0, chunk.samples.length);
        skip -= from;
        final int length = (chunk.samples.length - from).clamp(
          0,
          count - written,
        );
        audio.setRange(written, written + length, chunk.samples, from);
        written += length;
        if (written == count) break;
      }
      checkCancelled();
      if (written == 0) throw StateError('选区没有可解码的音频');
      await _clearingWorkers;
      worker = await _pool.acquire(
        config: config,
        allowDownload: !_offlineMode,
        onModelProgress: (_, _, _) {},
      );
      checkCancelled();
      final preview = await worker.transcribe(
        Float32List.sublistView(audio, 0, written),
      );
      checkCancelled();
      return preview.segments
          .where(
            (s) =>
                s.text.trim().isNotEmpty &&
                s.end > s.start &&
                s.start < end - start,
          )
          .map((s) {
            final double segmentStart = (start + s.start).clamp(start, end);
            final double segmentEnd = (start + s.end).clamp(segmentStart, end);
            return Segment(
              text: s.text,
              start: segmentStart,
              end: segmentEnd,
              language: s.language,
              words: s.words
                  .map(
                    (w) => Word(
                      text: w.text,
                      start: (start + w.start).clamp(segmentStart, segmentEnd),
                      end: (start + w.end).clamp(segmentStart, segmentEnd),
                    ),
                  )
                  .toList(),
            );
          })
          .toList();
    } finally {
      if (worker != null) _pool.release(worker);
      lease?.release();
      _activeFileTasks--;
      if (!_disposed) notifyListeners();
    }
  }

  /// 解码并识别一个文件。
  ///
  /// 返回识别结果与性能报告；如果是主界面任务，也会写回 [result] 字段。
  Future<({TranscriptionResult result, PerformanceReport report})?>
  transcribeFile(
    String path, {
    void Function(double? progress)? onProgress,
  }) async {
    if (_disposed) return null;
    _activeFileTasks++;
    try {
      return await _runFileTranscription(path, onProgress: onProgress);
    } finally {
      _activeFileTasks--;
      notifyListeners();
    }
  }

  Future<({TranscriptionResult result, PerformanceReport report})?>
  _runFileTranscription(
    String path, {
    void Function(double? progress)? onProgress,
  }) async {
    final int generation = _cancelGeneration;
    if (_decoder is ChunkedAudioDecoder) {
      return _transcribeChunkedFile(path, onProgress: onProgress);
    }
    // 并发下 busy 判定由 scheduler.acquire 阻塞完成，这里只拦掉重复点击。
    final TranscriptionTaskLease lease = await _scheduler.acquire(
      priority: TranscriptionTaskPriority.userTask,
      label: p.basename(path),
    );
    try {
      if (_disposed || generation != _cancelGeneration) return null;
      return await _transcribeFile(path, onProgress: onProgress);
    } finally {
      lease.release();
    }
  }

  Future<({TranscriptionResult result, PerformanceReport report})?>
  _transcribeFile(
    String path, {
    void Function(double? progress)? onProgress,
  }) async {
    final int generation = _cancelGeneration;
    // 只有非并发（capacity=1）或主界面显式调用时才清空。
    // 这里简单处理：只要是新的 _transcribeFile 就清空主界面旧状态，
    // 后来的会覆盖先来的。
    _filePath = path;
    _result = null;
    _elapsed = null;
    _performanceReport = null;
    _errorText = null;
    notifyListeners();

    Transcriber? worker;
    Duration? modelPreparationElapsed;
    final Stopwatch watch = Stopwatch()..start();
    final String startedModel = _config.modelId;
    try {
      _stage = JobStage.decoding;
      _statusText = '正在解码音频…';
      _progress = null;
      notifyListeners();

      final Stopwatch decodeWatch = Stopwatch()..start();
      final Float32List samples = await _decoder.decodeFile(path);
      final Duration decodeElapsed = decodeWatch.elapsed;
      if (generation != _cancelGeneration) return null;

      final Stopwatch preparationWatch = Stopwatch()..start();
      worker = await acquireWorker();
      modelPreparationElapsed = preparationWatch.elapsed;
      if (generation != _cancelGeneration) return null;
      if (worker == null) return null;

      _stage = JobStage.transcribing;
      _statusText = '正在识别…';
      _progress = 0;
      notifyListeners();

      final Stopwatch transcriptionWatch = Stopwatch()..start();
      final TranscriptionResult result = await worker.transcribe(
        samples,
        onProgress: (int done, int total) {
          final double p = total > 0 ? done / total : 0;
          _progress = p;
          _statusText = '正在识别… ${(p * 100).round()}%';
          onProgress?.call(p);
          notifyListeners();
        },
      );
      final Duration transcriptionElapsed = transcriptionWatch.elapsed;
      if (generation != _cancelGeneration) return null;

      _elapsed = watch.elapsed;
      final PerformanceReport report = PerformanceReport(
        generatedAt: DateTime.now(),
        fileName: p.basename(path),
        platform: Platform.operatingSystem,
        language: _config.language,
        audioDuration: result.duration,
        sampleCount: samples.length,
        segmentCount: result.length,
        elapsed: _elapsed!,
        decodeElapsed: decodeElapsed,
        transcriptionElapsed: transcriptionElapsed,
        modelPreparationElapsed: modelPreparationElapsed,
        modelBytes: _modelBytes > 0 ? _modelBytes : null,
        numThreads: _config.numThreads,
        useItn: _config.useItn,
        partialInterval: _config.partialInterval,
        inputGainDb: _config.inputGainDb,
        vadThreshold: _config.vad.threshold,
        minSilenceDuration: _config.vad.minSilenceDuration,
        minSpeechDuration: _config.vad.minSpeechDuration,
        maxSpeechDuration: _config.vad.maxSpeechDuration,
      );

      // 写回主状态，供首页预览/导出
      _result = result;
      _performanceReport = report;
      _statusText = '识别完成：${result.subtitleCount}';
      _progress = 1;
      if (!result.isEmpty) _markProjectChanged();
      unawaited(
        telemetry?.capture(
          'asr_finished',
          properties: <String, Object?>{
            'model': startedModel,
            'language': _config.language,
            'audio_seconds': result.duration.round(),
            'segment_count': result.length,
            'elapsed_ms': _elapsed!.inMilliseconds,
            'num_threads': _config.numThreads,
            'streaming': false,
          },
        ),
      );
      return (result: result, report: report);
    } on AudioDecodeException catch (error) {
      if (generation != _cancelGeneration) return null;
      _errorText = error.message;
      _statusText = '解码失败';
      unawaited(telemetry?.captureError(error, context: 'asr_decode'));
      return null;
    } on Object catch (error, stack) {
      if (generation != _cancelGeneration) return null;
      _errorText = _humanize(error);
      _statusText = '识别失败';
      unawaited(telemetry?.captureError(error, stackTrace: stack, context: 'asr'));
      return null;
    } finally {
      if (worker != null) _pool.release(worker);
      _stage = JobStage.idle;
      notifyListeners();
    }
  }

  Future<({TranscriptionResult result, PerformanceReport report})?>
  _transcribeChunkedFile(
    String path, {
    void Function(double? progress)? onProgress,
  }) async {
    final int generation = _cancelGeneration;
    final AsrConfig config = _config;
    VideoTranscriptionReport? diagnostics;
    _filePath = path;
    _result = null;
    _elapsed = null;
    _performanceReport = null;
    _errorText = null;
    try {
      final TranscriptionResult result = await _transcribeAudioStream(
        path,
        taskPriority: TranscriptionTaskPriority.userTask,
        isFileTask: true,
        onUpdate: (TranscriptionResult update) {
          if (_disposed || generation != _cancelGeneration) return;
          // 只保存定稿字幕。临时结果不进入项目或异常恢复快照。
          final List<Segment> finals = update.segments
              .where((Segment segment) => segment.isFinal)
              .toList(growable: false);
          if (_filePath == path) {
            _result = update.copyWith(segments: finals);
            notifyListeners();
          }
          onProgress?.call(null);
        },
        onDiagnostics: (VideoTranscriptionReport report) =>
            diagnostics = report,
      );
      if (_disposed || generation != _cancelGeneration) return null;
      final VideoTranscriptionReport measured = diagnostics!;
      final PerformanceReport report = PerformanceReport(
        generatedAt: DateTime.now(),
        fileName: p.basename(path),
        platform: Platform.operatingSystem,
        language: config.language,
        audioDuration: result.duration,
        sampleCount: measured.processedSamples,
        segmentCount: result.length,
        elapsed: measured.decodeElapsed + measured.transcriptionElapsed,
        decodeElapsed: measured.decodeElapsed,
        transcriptionElapsed: measured.transcriptionElapsed,
        modelPreparationElapsed: measured.modelPreparationElapsed,
        peakRssBytes: measured.peakRssBytes,
        firstFinalElapsed: measured.firstFinalElapsed,
        chunkCount: measured.chunkCount,
        modelBytes: _modelBytes > 0 ? _modelBytes : null,
        numThreads: config.numThreads,
        useItn: config.useItn,
        partialInterval: config.partialInterval,
        inputGainDb: config.inputGainDb,
        vadThreshold: config.vad.threshold,
        minSilenceDuration: config.vad.minSilenceDuration,
        minSpeechDuration: config.vad.minSpeechDuration,
        maxSpeechDuration: config.vad.maxSpeechDuration,
      );
      if (_filePath == path) {
        _result = result;
        _elapsed = report.elapsed;
        _performanceReport = report;
        _statusText = '识别完成：${result.subtitleCount}';
        _progress = 1;
        if (!result.isEmpty) _markProjectChanged();
        notifyListeners();
      }
      unawaited(
        telemetry?.capture(
          'asr_finished',
          properties: <String, Object?>{
            'model': config.modelId,
            'language': config.language,
            'audio_seconds': result.duration.round(),
            'segment_count': result.length,
            'elapsed_ms': report.elapsed.inMilliseconds,
            'num_threads': config.numThreads,
            'streaming': true,
          },
        ),
      );
      onProgress?.call(1);
      return (result: result, report: report);
    } on Object {
      // 共用管线已记录具体错误及诊断；保留已定稿字幕供校对或导出。
      if (!_disposed && generation == _cancelGeneration) {
        if (_filePath == path && _result?.isEmpty == false) {
          _markProjectChanged();
        }
        notifyListeners();
      }
      return null;
    }
  }

  /// 以流式会话转写视频音轨，逐段回报字幕，但不覆盖当前项目结果。
  ///
  /// 播放列表预处理复用同一个 worker，避免额外加载一份约 240 MB 的模型。
  Future<TranscriptionResult> transcribeVideoStream(
    String path, {
    AudioStreamSelection audioTrack = const AudioStreamSelection(),
    VideoTranscriptionUpdate? onUpdate,
    bool Function()? isCancelled,
    TranscriptionTaskPriority taskPriority =
        TranscriptionTaskPriority.currentVideo,
    TranscriptionResult? initialResult,
    Duration startAt = Duration.zero,
    Duration progressTimeout = const Duration(seconds: 30),
    VideoTranscriptionDiagnosticsCallback? onDiagnostics,
  }) async {
    if (busy) throw StateError('当前正在处理另一个文件');
    return _transcribeAudioStream(
      path,
      audioTrack: audioTrack,
      onUpdate: onUpdate,
      isCancelled: isCancelled,
      taskPriority: taskPriority,
      initialResult: initialResult,
      startAt: startAt,
      progressTimeout: progressTimeout,
      onDiagnostics: onDiagnostics,
    );
  }

  Future<TranscriptionResult> _transcribeAudioStream(
    String path, {
    AudioStreamSelection audioTrack = const AudioStreamSelection(),
    VideoTranscriptionUpdate? onUpdate,
    bool Function()? isCancelled,
    TranscriptionTaskPriority taskPriority =
        TranscriptionTaskPriority.currentVideo,
    TranscriptionResult? initialResult,
    Duration startAt = Duration.zero,
    Duration progressTimeout = const Duration(seconds: 30),
    VideoTranscriptionDiagnosticsCallback? onDiagnostics,
    bool isFileTask = false,
  }) async {
    final String taskLabel = isFileTask ? '文件转写' : '视频字幕转写';
    if (startAt < Duration.zero) {
      throw ArgumentError.value(startAt, 'startAt', '不能小于 0');
    }
    if (progressTimeout <= Duration.zero) {
      throw ArgumentError.value(progressTimeout, 'progressTimeout', '必须大于 0');
    }
    final int generation = _cancelGeneration;
    final DateTime requestedAt = DateTime.now();
    _processedAudio = Duration.zero;
    TranscriptionTaskLease? lease;
    DateTime startedAt = requestedAt;
    LiveSession? session;
    StreamSubscription<Segment>? subscription;
    StreamIterator<DecodedAudioChunk>? chunks;
    Transcriber? worker;
    Duration decodeElapsed = Duration.zero;
    Duration transcriptionElapsed = Duration.zero;
    Duration modelPreparationElapsed = Duration.zero;
    Duration? firstFinalElapsed;
    int decodedSamples = 0;
    int processedSamples = 0;
    int chunkCount = 0;
    int peakRssBytes = ProcessInfo.currentRss;
    DateTime lastProgressAt = requestedAt;
    bool reportEmitted = false;
    bool completedSuccessfully = false;
    final Stopwatch taskWatch = Stopwatch();
    final Completer<Never> streamFailure = Completer<Never>();
    unawaited(
      streamFailure.future.then<void>(
        (_) {},
        onError: (Object _, StackTrace _) {},
      ),
    );

    Future<T> withCancellation<T>(Future<T> operation) {
      final Completer<T> cancelled = Completer<T>();
      final Timer timer = Timer.periodic(const Duration(milliseconds: 100), (
        _,
      ) {
        if (cancelled.isCompleted) return;
        try {
          if (_videoTaskCancelled(lease, generation, isCancelled)) {
            cancelled.completeError(StateError('$taskLabel已取消'));
          }
        } on Object catch (error, stack) {
          cancelled.completeError(error, stack);
        }
      });
      return Future.any<T>(<Future<T>>[
        operation,
        cancelled.future,
        streamFailure.future,
      ]).whenComplete(timer.cancel);
    }

    void sampleRss() {
      final int current = ProcessInfo.currentRss;
      if (current > peakRssBytes) peakRssBytes = current;
    }

    void emitReport(bool completed) {
      if (reportEmitted) return;
      reportEmitted = true;
      final source = worker;
      sampleRss();
      final VideoTranscriptionReport report = VideoTranscriptionReport(
        path: path,
        startedAt: startedAt,
        queueWait: startedAt.difference(requestedAt),
        elapsed: taskWatch.elapsed,
        decodeElapsed: decodeElapsed,
        transcriptionElapsed: transcriptionElapsed,
        decodedSamples: decodedSamples,
        processedSamples: processedSamples,
        chunkCount: chunkCount,
        peakRssBytes: peakRssBytes,
        lastProgressAt: lastProgressAt,
        completed: completed,
        modelPreparationElapsed: modelPreparationElapsed,
        firstFinalElapsed: firstFinalElapsed,
        audioTrackIndex: audioTrack.index,
        runtimeInfo: source is AsrRuntimeSource
            ? (source as AsrRuntimeSource).runtimeInfo
            : null,
      );
      if (!isFileTask) _videoTranscriptionReport = report;
      onDiagnostics?.call(report);
    }

    try {
      final TranscriptionTaskLease acquiredLease = await _scheduler.acquire(
        priority: taskPriority,
        label: p.basename(path),
      );
      lease = acquiredLease;
      if (_disposed ||
          generation != _cancelGeneration ||
          (isCancelled?.call() ?? false)) {
        throw StateError('视频字幕转写已取消');
      }
      if (acquiredLease.pauseRequested) {
        throw TranscriptionTaskPreempted(acquiredLease.pauseReason ?? '高优先级任务');
      }
      startedAt = DateTime.now();
      taskWatch.start();
      final decoder = audioTrack.bind(_decoder);
      final bool canResume =
          startAt == Duration.zero || decoder is ResumableChunkedAudioDecoder;
      final Duration effectiveStartAt = canResume ? startAt : Duration.zero;
      final TranscriptionResult? seed = canResume ? initialResult : null;
      final double startSeconds = effectiveStartAt.inMicroseconds / 1000000;
      final int indexOffset = seed == null
          ? 0
          : seed.segments.where((Segment segment) => segment.isFinal).length;
      final List<Segment> finals = <Segment>[
        if (seed != null)
          ...seed.segments.where((Segment segment) => segment.isFinal),
      ];
      Segment? partial;

      TranscriptionResult currentResult() => TranscriptionResult(
        segments: <Segment>[...finals, ?partial],
        duration: startSeconds + decodedSamples / kSampleRate,
        language: seed?.language ?? _config.language,
      );

      void emitUpdate() {
        if (_disposed || generation != _cancelGeneration) return;
        onUpdate?.call(currentResult());
      }

      final Stopwatch preparationWatch = Stopwatch()..start();
      try {
        worker = await acquireWorker();
      } finally {
        modelPreparationElapsed = preparationWatch.elapsed;
        sampleRss();
      }
      if (worker == null) {
        throw StateError(_errorText ?? '识别模型未就绪');
      }
      if (_videoTaskCancelled(lease, generation, isCancelled)) {
        throw StateError('视频字幕转写已取消');
      }
      _stage = JobStage.decoding;
      _errorText = null;
      _progress = null;
      _statusText = isFileTask ? '正在解码音频…' : '正在解码视频音轨…';
      notifyListeners();
      _stage = JobStage.transcribing;
      _progress = 0;
      _statusText = '正在$taskLabel…';
      notifyListeners();
      final LiveSession activeSession = await withCancellation<LiveSession>(
        worker.startLive().timeout(progressTimeout),
      );
      session = activeSession;
      if (_videoTaskCancelled(lease, generation, isCancelled)) {
        throw StateError('视频字幕转写已取消');
      }
      final Completer<void> completed = Completer<void>();
      // 识别器可以在消费音频时提前报错；在最后等待收尾前也注册错误处理。
      unawaited(
        completed.future.then<void>(
          (_) {},
          onError: (Object _, StackTrace _) {},
        ),
      );
      subscription = activeSession.segments.listen(
        (Segment segment) {
          if (_disposed || generation != _cancelGeneration) return;
          final Segment shifted = _offsetVideoSegment(
            segment,
            startSeconds,
            indexOffset,
          );
          if (shifted.isFinal) {
            firstFinalElapsed ??= taskWatch.elapsed;
            finals.add(shifted);
            partial = null;
          } else {
            partial = shifted;
          }
          lastProgressAt = DateTime.now();
          sampleRss();
          emitUpdate();
        },
        onError: (Object error, StackTrace stack) {
          if (!streamFailure.isCompleted) {
            streamFailure.completeError(error, stack);
          }
          if (!completed.isCompleted) completed.completeError(error, stack);
        },
        onDone: () {
          if (!completed.isCompleted) completed.complete();
        },
      );
      final StreamIterator<DecodedAudioChunk> audioChunks =
          StreamIterator<DecodedAudioChunk>(
            _videoAudioChunks(path, decoder, startAt: effectiveStartAt),
          );
      chunks = audioChunks;

      Future<bool> moveNextWithCancellation() {
        final Future<bool> next = audioChunks.moveNext().timeout(
          progressTimeout,
          onTimeout: () {
            throw VideoTranscriptionStalledException(
              path: path,
              phase: '音频解码',
              timeout: progressTimeout,
            );
          },
        );
        return withCancellation(next);
      }

      while (true) {
        final Stopwatch decodeWatch = Stopwatch()..start();
        final bool hasNext;
        try {
          hasNext = await moveNextWithCancellation();
        } finally {
          decodeElapsed += decodeWatch.elapsed;
        }
        if (!hasNext) break;
        final DecodedAudioChunk decoded = audioChunks.current;
        if (_videoTaskCancelled(lease, generation, isCancelled)) {
          throw StateError('视频字幕转写已取消');
        }
        decodedSamples += decoded.samples.length;
        chunkCount++;
        _progress = null;
        _statusText =
            '正在$taskLabel… 已解码 ${(startSeconds + decodedSamples / kSampleRate).round()} 秒，'
            '已识别 ${(processedSamples / kSampleRate).round()} 秒';
        notifyListeners();
        final Stopwatch transcribeWatch = Stopwatch()..start();
        try {
          await withCancellation(
            activeSession.accept(decoded.samples).timeout(progressTimeout),
          );
        } on TimeoutException {
          throw VideoTranscriptionStalledException(
            path: path,
            phase: '语音识别',
            timeout: progressTimeout,
          );
        } finally {
          transcriptionElapsed += transcribeWatch.elapsed;
        }
        if (_videoTaskCancelled(lease, generation, isCancelled)) {
          throw StateError('视频字幕转写已取消');
        }
        processedSamples += decoded.samples.length;
        _processedAudio =
            effectiveStartAt +
            Duration(microseconds: processedSamples * 1000000 ~/ kSampleRate);
        lastProgressAt = DateTime.now();
        sampleRss();
        _progress = null;
        _statusText =
            '正在$taskLabel… 已识别 ${(startSeconds + processedSamples / kSampleRate).round()} 秒';
        notifyListeners();
        emitUpdate();
      }
      _statusText =
          '正在完成$taskLabel… 已识别 ${(startSeconds + processedSamples / kSampleRate).round()} 秒';
      notifyListeners();
      if (_videoTaskCancelled(lease, generation, isCancelled)) {
        throw StateError('视频字幕转写已取消');
      }
      final Stopwatch finishWatch = Stopwatch()..start();
      try {
        await withCancellation(activeSession.finish().timeout(progressTimeout));
      } on TimeoutException {
        throw VideoTranscriptionStalledException(
          path: path,
          phase: '语音识别收尾',
          timeout: progressTimeout,
        );
      } finally {
        transcriptionElapsed += finishWatch.elapsed;
      }
      session = null;
      try {
        await completed.future.timeout(progressTimeout);
      } on TimeoutException {
        throw VideoTranscriptionStalledException(
          path: path,
          phase: '字幕结果收尾',
          timeout: progressTimeout,
        );
      }
      if (_videoTaskCancelled(lease, generation, isCancelled)) {
        throw StateError('视频字幕转写已取消');
      }
      final TranscriptionResult result = TranscriptionResult(
        segments: List<Segment>.unmodifiable(finals),
        duration: startSeconds + decodedSamples / kSampleRate,
        language: seed?.language ?? _config.language,
      );
      onUpdate?.call(result);
      _progress = 1;
      _statusText = '$taskLabel完成：${result.subtitleCount}';
      completedSuccessfully = true;
      emitReport(true);
      return result;
    } on TranscriptionTaskPreempted {
      emitReport(false);
      _errorText = null;
      _statusText = '视频字幕转写已暂停，等待高优先级任务结束';
      rethrow;
    } on VideoTranscriptionStalledException catch (error) {
      emitReport(false);
      _errorText = error.message;
      _statusText = '视频字幕转写无进展，可重试';
      rethrow;
    } on AudioDecodeException catch (error) {
      emitReport(false);
      _errorText = error.message;
      _statusText = '视频音轨解码失败';
      rethrow;
    } on Object catch (error) {
      emitReport(false);
      _errorText = _humanize(error);
      _statusText = '视频字幕转写失败';
      rethrow;
    } finally {
      const Duration cleanupTimeout = Duration(seconds: 2);
      try {
        await session?.finish().timeout(cleanupTimeout);
      } on Object {
        // 主错误由上层处理；这里只保证实时会话尽量释放。
      }
      try {
        await chunks?.cancel().timeout(cleanupTimeout);
      } on Object {
        // 解码器异常时不再阻塞任务收尾。
      }
      try {
        await subscription?.cancel().timeout(cleanupTimeout);
      } on Object {
        // 底层异常不能跳过 worker 和调度租约的释放。
      }
      taskWatch.stop();
      try {
        if (worker != null) {
          if (completedSuccessfully) {
            _pool.release(worker);
          } else {
            await _pool.discard(worker).timeout(const Duration(seconds: 12));
          }
        }
      } on Object {
        // discard 先移出池，销毁异常不覆盖原错误或阻止释放租约。
      } finally {
        if (!reportEmitted) emitReport(completedSuccessfully);
        _stage = JobStage.idle;
        lease?.release();
        notifyListeners();
      }
    }
  }

  Stream<DecodedAudioChunk> _videoAudioChunks(
    String path,
    AudioDecoder decoder, {
    Duration startAt = Duration.zero,
  }) async* {
    final ResumableChunkedAudioDecoder? resumable =
        decoder is ResumableChunkedAudioDecoder
        ? decoder as ResumableChunkedAudioDecoder
        : null;
    if (startAt > Duration.zero && resumable != null) {
      yield* resumable.decodeFileChunksFrom(path, startAt: startAt);
      return;
    }
    if (decoder is ChunkedAudioDecoder) {
      yield* (decoder as ChunkedAudioDecoder).decodeFileChunks(path);
      return;
    }
    final Float32List samples = await decoder.decodeFile(path);
    const int chunkSize = kSampleRate * 2;
    for (int offset = 0; offset < samples.length; offset += chunkSize) {
      final int end = (offset + chunkSize).clamp(0, samples.length).toInt();
      yield DecodedAudioChunk(
        Float32List.sublistView(samples, offset, end),
        isLast: end == samples.length,
      );
    }
  }

  bool _videoTaskCancelled(
    TranscriptionTaskLease? lease,
    int generation,
    bool Function()? isCancelled,
  ) {
    if (lease?.pauseRequested == true) {
      throw TranscriptionTaskPreempted(lease?.pauseReason ?? '高优先级任务');
    }
    return _disposed ||
        generation != _cancelGeneration ||
        (isCancelled?.call() ?? false);
  }

  Segment _offsetVideoSegment(
    Segment segment,
    double offsetSeconds,
    int indexOffset,
  ) {
    return segment.copyWith(
      start: segment.start + offsetSeconds,
      end: segment.end + offsetSeconds,
      words: segment.words
          .map(
            (Word word) => Word(
              text: word.text,
              start: word.start + offsetSeconds,
              end: word.end + offsetSeconds,
            ),
          )
          .toList(growable: false),
      index: segment.index < 0 ? segment.index : segment.index + indexOffset,
    );
  }

  /// 为当前识别结果自动标注说话人。
  ///
  /// 说话人分离需要重新读取当前媒体文件，因此导入的独立字幕只有在项目
  /// 已绑定媒体路径时才能使用。分离结果只写回字幕段的 speaker 字段，
  /// 不会覆盖文字、时间戳或已有译文。
  Future<void> diarizeCurrentResult({
    int numClusters = -1,
    double threshold = 0.9,
  }) async {
    if (busy) return;
    final TranscriptionResult? source = _result;
    final String? path = _filePath;
    if (source == null) throw StateError('还没有可标注的识别结果');
    if (path == null || path.trim().isEmpty) {
      throw StateError('自动说话人分离需要绑定原媒体文件');
    }
    final SpeakerDiarizationOptions options = SpeakerDiarizationOptions(
      numClusters: numClusters,
      threshold: threshold,
    );
    options.validate();

    final int generation = _cancelGeneration;
    _stage = JobStage.diarizing;
    _errorText = null;
    _progress = null;
    _statusText = '正在准备说话人模型…';
    notifyListeners();
    try {
      final SpeakerDiarizationModelPaths paths = await _speakerModels.ensure(
        allowDownload: !_offlineMode,
        progress: _onModelProgress,
      );
      if (_disposed || generation != _cancelGeneration) return;

      _statusText = '正在解码音频…';
      _progress = null;
      notifyListeners();
      final Float32List samples = await _decoder.decodeFile(path);
      if (_disposed || generation != _cancelGeneration) return;

      _statusText = '正在分析说话人…';
      _progress = null;
      notifyListeners();
      final List<SpeakerDiarizationSpan> spans = await _diarize(
        samples,
        paths,
        options,
      );
      if (_disposed || generation != _cancelGeneration) return;

      final TranscriptionResult labeled = applySpeakerDiarization(
        source,
        spans,
      );
      _result = labeled;
      final Set<String> speakers = labeled.segments
          .map((Segment segment) => segment.speaker)
          .whereType<String>()
          .toSet();
      _statusText = '说话人标注完成：${speakers.length} 位';
      _progress = 1;
      _markProjectChanged();
    } on AudioDecodeException catch (error) {
      if (_disposed || generation != _cancelGeneration) return;
      _errorText = error.message;
      _statusText = '解码失败';
      _progress = null;
    } on Object catch (error) {
      if (_disposed || generation != _cancelGeneration) return;
      _errorText = _humanize(error);
      _statusText = '说话人标注失败';
      _progress = null;
    } finally {
      _stage = JobStage.idle;
      notifyListeners();
    }
  }

  /// 翻译当前识别结果，每个批次完成后立即写回并刷新界面。
  ///
  /// [provider] 由界面或调用方创建，API Key 的读取和 provider 生命周期不放进
  /// 状态机。翻译失败时保留已经成功返回的译文，方便继续校对或重试。
  Future<TranscriptionResult?> translateCurrentResult(
    TranslationProvider provider, {
    bool replaceExisting = false,
    String targetLanguage = 'ZH',
    int batchSize = 8,
    int initialBatchSize = 1,
    int maxConcurrentBatches = 3,
    int maxRetries = 2,
    Duration retryDelay = const Duration(milliseconds: 250),
    int contextWindowSize = 15,
  }) async {
    if (busy) return null;
    final int generation = _cancelGeneration;
    final TranscriptionResult? source = _result;
    if (source == null) throw StateError('还没有可翻译的识别结果');
    _stage = JobStage.translating;
    _errorText = null;
    _progress = 0;
    _statusText = '正在翻译…';
    notifyListeners();
    try {
      final TranscriptionResult translated = await translateResult(
        source,
        provider,
        to: targetLanguage,
        batchSize: batchSize,
        initialBatchSize: initialBatchSize,
        maxConcurrentBatches: maxConcurrentBatches,
        skipTranslated: !replaceExisting,
        maxRetries: maxRetries,
        retryDelay: retryDelay,
        contextWindowSize: contextWindowSize,
        isCancelled: () => _disposed || generation != _cancelGeneration,
        onPartialResult: (TranscriptionResult partial, int done, int total) {
          // 重译整轨时暂存新批次，出错或取消后仍可继续使用原来的译文。
          if (replaceExisting || _disposed || generation != _cancelGeneration) {
            return;
          }
          _result = partial;
          _markProjectChanged();
          notifyListeners();
        },
        onProgress: (int done, int total) {
          _progress = total > 0 ? done / total : null;
          _statusText = total > 0
              ? '正在翻译… ${(done / total * 100).round()}%'
              : '正在翻译…';
          notifyListeners();
        },
      );
      if (_disposed || generation != _cancelGeneration) return null;
      _result = translated;
      if (replaceExisting && !identical(source, translated)) {
        _markProjectChanged();
      }
      _progress = 1;
      _statusText = '翻译完成：${translated.subtitleCount}';
      return translated;
    } on Object catch (error) {
      if (_disposed || generation != _cancelGeneration) return null;
      _errorText = _humanize(error);
      _progress = null;
      _statusText = '翻译失败';
      return null;
    } finally {
      _stage = JobStage.idle;
      notifyListeners();
    }
  }

  /// 把结果渲染成指定格式的文本（`srt`/`vtt`/`json`/`txt`）。
  ///
  /// 只负责生成内容，落盘交给界面层 —— 三端的保存对话框差异很大
  /// （macOS 走 sandbox 授权、Android 走 SAF），不该混进状态机里。
  String renderResult(String format) {
    final TranscriptionResult? result = _result;
    if (result == null) throw StateError('还没有可导出的识别结果');
    return renderSubtitles(result, format);
  }

  /// 把异常转成能直接给用户看的一行中文。
  ///
  /// 翻译层的网络异常（TLS 握手中断、超时等）由 [describeTranslationError]
  /// 给出中文说明；其它异常仍是 StateError 取 message、其余取原文去前缀。
  String _humanize(Object error) => describeTranslationError(error);

  bool _sameConfig(AsrConfig a, AsrConfig b) {
    final VadConfig av = a.vad;
    final VadConfig bv = b.vad;
    return a.language == b.language &&
        a.modelId == b.modelId &&
        a.useItn == b.useItn &&
        a.numThreads == b.numThreads &&
        a.partialInterval == b.partialInterval &&
        a.inputGainDb == b.inputGainDb &&
        a.provider == b.provider &&
        av.threshold == bv.threshold &&
        av.minSilenceDuration == bv.minSilenceDuration &&
        av.minSpeechDuration == bv.minSpeechDuration &&
        av.maxSpeechDuration == bv.maxSpeechDuration &&
        av.windowSize == bv.windowSize;
  }

  void _markProjectChanged() {
    _projectRevision++;
  }

  /// 关闭识别 isolate。`dispose()` 不能 await，测试与显式收尾用这个。
  Future<void> shutdown() async {
    _cancelGeneration++;
    if (_ownsPool || busy) await _clearWorkers();
  }

  /// 取消当前准备、解码、识别、翻译或说话人标注操作，并阻止迟到的异步结果写回。
  ///
  /// 翻译和说话人标注都是对已有结果的后处理，取消时必须保留原字幕；
  /// 只有新转写阶段才清空尚未完成的结果。
  Future<void> cancelCurrentTask() async {
    if (!busy && _scheduler.activeLeases.isEmpty) return;
    _cancelGeneration++;
    if (_stage == JobStage.decoding || _stage == JobStage.transcribing) {
      _result = null;
    }
    _progress = null;
    _errorText = null;
    _statusText = '处理已取消';
    notifyListeners();
    await _clearWorkers();
  }

  @override
  void dispose() {
    _disposed = true;
    // ChangeNotifier.dispose 是同步的，isolate 的关闭只能放后台跑。
    unawaited(shutdown());
    super.dispose();
  }
}
