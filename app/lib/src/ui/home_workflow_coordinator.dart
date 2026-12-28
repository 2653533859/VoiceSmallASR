/// 首页项目恢复、批量队列与性能历史的业务协调器。
library;

import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/widgets.dart';
import 'package:vsasr_app/src/asr/segment.dart';
import 'package:vsasr_app/src/diagnostics/performance_log_store.dart';
import 'package:vsasr_app/src/diagnostics/performance_report.dart';
import 'package:vsasr_app/src/project/project_file.dart';
import 'package:vsasr_app/src/settings/app_settings.dart';
import 'package:vsasr_app/src/ui/batch_queue_store.dart';
import 'package:vsasr_app/src/ui/batch_transcription_controller.dart';
import 'package:vsasr_app/src/ui/live_controller.dart';
import 'package:vsasr_app/src/ui/transcribe_controller.dart';

/// 首页辅助持久化失败时交给界面显示的错误回调。
typedef HomeWorkflowErrorCallback = void Function(String message);

/// 项目恢复弹窗回调：true 表示恢复成功，false 表示用户明确放弃，null 表示取消或恢复失败。
typedef HomeProjectRecoveryCallback = Future<bool?> Function(
  VsasrProject project,
);

/// 批量队列恢复弹窗回调：true 表示恢复，false 表示放弃，null 表示取消。
typedef HomeBatchRecoveryCallback = Future<bool?> Function(
  BatchQueueSnapshot snapshot,
  int pendingCount,
);

/// 集中管理首页跨页面生命周期的业务状态，不持有 [BuildContext]。
class HomeWorkflowCoordinator extends ChangeNotifier
    with WidgetsBindingObserver {
  HomeWorkflowCoordinator({
    required this.controller,
    required this.live,
    required this._settings,
    required this._autosave,
    required this._batchQueue,
    required this._performanceLog,
    required this.onError,
    this.onConfirmExit,
    this.onSavePlayback,
  }) : batch = BatchTranscriptionController(transcriber: controller);

  final TranscribeController controller;
  final LiveController? live;
  final HomeWorkflowErrorCallback onError;
  final Future<bool> Function()? onConfirmExit;
  final Future<void> Function()? onSavePlayback;
  final AppSettingsRepository? _settings;
  final ProjectAutosaveStore _autosave;
  final BatchQueueStore _batchQueue;
  final PerformanceLogStore _performanceLog;

  final BatchTranscriptionController batch;
  final List<PerformanceLogEntry> _performanceHistory = <PerformanceLogEntry>[];
  final Set<String> _performanceHistoryKeys = <String>{};

  List<String> _recentProjects = <String>[];
  int _recentProjectsGeneration = 0;
  Timer? _autosaveTimer;
  int _observedRevision = 0;
  VsasrProject? _pendingProject;
  ProjectAutosaveStore? _pendingSource;
  VsasrProject? _savedProject;
  Future<void> _autosaveWrites = Future<void>.value();
  Future<bool>? _sessionOpening;
  Future<void>? _closing;
  Future<AppExitResponse>? _exitRequest;
  final _drafts = <ProjectAutosaveStore>[];
  final _draftMedia = <ProjectAutosaveStore, String>{};

  bool hasSubtitleDraft(String path) =>
      _savedProject?.mediaPath == path || _draftMedia.containsValue(path);

  // 只给当前影片提供显式恢复。保留原稿，不切换播放位置或覆盖其他文件。
  Future<TranscriptionResult?> subtitleDraftFor(
    String path, {TranscriptionResult? excluding}
  ) async {
    final current = _savedProject;
    if (current != null && current.mediaPath == path &&
        !identical(current.result, excluding)) {
      return current.result;
    }
    for (final draft in _drafts.toList()) {
      if (_draftMedia[draft] != path) continue;
      final project = await draft.load();
      if (project?.mediaPath == path && _drafts.contains(draft)) {
        return project?.result;
      }
    }
    return null;
  }

  Future<void> _indexDrafts(List<ProjectAutosaveStore> drafts) async {
    for (final draft in drafts) {
      if (_disposed || _detached) return;
      try {
        final project = await draft.load();
        final path = project?.mediaPath;
        if (path != null &&
            project!.result.length > 0 &&
            _drafts.contains(draft)) {
          _draftMedia[draft] = path;
        }
      } on Object {
        // 无法读取的单份旧草稿不阻断其余入口。
      }
    }
    if (!_disposed && !_detached && drafts.isNotEmpty) notifyListeners();
  }

  /// 即使原稿来自缓存或外挂，整片重识别完成时也要有一份独立退路。
  Future<void> backupTranscript(VsasrProject previous) async {
    final store = _autosave;
    final path = previous.mediaPath;
    if (store is! FileProjectAutosaveStore || path == null) return;
    _flushAutosave();
    await _autosaveWrites;
    final draft = await store.saveDraft(previous);
    _drafts.insert(0, draft);
    _draftMedia[draft] = path;
    if (!_disposed && !_detached) notifyListeners();
  }

  /// 手动换一份外挂前先归档同片已编辑的文稿，避免写入新稿时丢失校对。
  Future<void> preserveSubtitleDraft(String path) async {
    final store = _autosave;
    if (store is! FileProjectAutosaveStore) return;
    _flushAutosave();
    await _autosaveWrites;
    if (_savedProject?.mediaPath != path) return;
    final draft = await store.keepDraft();
    _drafts.insert(0, draft);
    _draftMedia[draft] = path;
    _savedProject = null;
    if (!_disposed && !_detached) notifyListeners();
  }
  bool _reviewing = false;
  ProjectAutosaveStore? _restoredDraft;
  TranscriptionResult? _restoredResult;
  VsasrProject? _recoveryPreview;
  DateTime? _draftModified;
  Timer? _batchQueueTimer;
  Future<void>? _batchQueueFuture;
  int _batchQueueRequestedRevision = 0;
  int _batchQueueSavedRevision = 0;
  bool _batchQueueFailureNotified = false;
  bool _batchQueueRecoveryPromptShown = false;
  Future<void>? _performanceHistoryLoad;
  Future<void> _performanceWriteChain = Future<void>.value();
  bool _batchWasRunning = false;
  bool _liveWasBusy = false;
  bool _detached = false;
  bool _initialized = false;
  bool _disposed = false;

  List<String> get recentProjects => List<String>.unmodifiable(_recentProjects);

  List<PerformanceLogEntry> get performanceHistory =>
      List<PerformanceLogEntry>.unmodifiable(_performanceHistory);

  bool get hasPerformanceHistory => _performanceHistory.isNotEmpty;

  bool get batchBusy => batch.running || batch.paused;
  VsasrProject? get recoveryPreview => _recoveryPreview;
  DateTime? get draftModified => _draftModified;
  int get draftCount => _drafts.length;
  bool get endingSession => _detached;

  /// 注册监听并启动性能历史加载；恢复和最近项目在首帧之后由页面调用。
  void init() {
    if (_initialized || _disposed) return;
    _initialized = true;
    WidgetsBinding.instance.addObserver(this);
    _observedRevision = controller.projectRevision;
    controller.addListener(_onControllerChanged);
    batch.addListener(_onBatchChanged);
    if (live != null) {
      _liveWasBusy = live!.busy;
      live!.addListener(_onLiveChanged);
    }
    _performanceHistoryLoad = _loadPerformanceHistory();
  }

  Future<void> loadRecentProjects() async {
    final int generation = _recentProjectsGeneration;
    try {
      final AppSettingsRepository settings =
          _settings ?? AppSettingsRepository();
      final List<String> projects = await settings.loadRecentProjects();
      if (_disposed || generation != _recentProjectsGeneration) return;
      _recentProjects = projects;
      notifyListeners();
    } on Object {
      // 最近项目只是辅助入口，偏好存储不可用时不影响主流程。
    }
  }

  Future<void> rememberRecentProject(String path) async {
    final String? normalizedPath = normalizeRecentProjectPath(path);
    if (normalizedPath == null) return;
    final int generation = ++_recentProjectsGeneration;
    try {
      final AppSettingsRepository settings =
          _settings ?? AppSettingsRepository();
      final List<String> projects = await settings.rememberRecentProject(
        normalizedPath,
      );
      if (_disposed || generation != _recentProjectsGeneration) return;
      _recentProjects = projects;
      notifyListeners();
    } on Object {
      // 保存/打开已成功时，最近项目写入失败不应覆盖主结果。
    }
  }

  /// 项目文件的默认读取器使用 dart:io；外部 URI 会先复制到应用支持目录。
  String? normalizeRecentProjectPath(String path) {
    final String value = path.trim();
    if (value.isEmpty) return null;
    if (RegExp(r'^[A-Za-z]:[\\/]').hasMatch(value)) return value;
    final Uri? uri = Uri.tryParse(value);
    if (uri == null || uri.scheme.isEmpty) return value;
    if (uri.scheme == 'file') {
      try {
        return uri.toFilePath();
      } on Object {
        return null;
      }
    }
    return null;
  }

  Future<String?> projectPathForRecent({
    required VsasrProject project,
    required String? externalPath,
    required String identity,
    bool refreshCache = false,
  }) async {
    if (Platform.isAndroid &&
        externalPath != null &&
        _recentProjects.contains(externalPath) &&
        !refreshCache) {
      return externalPath;
    }
    if (!Platform.isAndroid && externalPath != null) {
      final String? normalized = normalizeRecentProjectPath(externalPath);
      if (normalized != null) return normalized;
    }
    try {
      return await const ProjectFileStore().cacheForRecentProject(
        project,
        identity: identity,
      );
    } on Object {
      // 最近项目只是辅助入口，缓存失败不应阻断项目打开或保存。
      return null;
    }
  }

  Future<void> loadRecovery({
    required HomeProjectRecoveryCallback onProjectRecovery,
    required HomeBatchRecoveryCallback onBatchRecovery,
    bool inlineRecovery = false,
  }) async {
    if (_sessionOpening != null || _disposed || _detached) return;
    final unclean = await (_sessionOpening = _openSession());
    if (_disposed || _detached) return;
    // 不在退出链中等待任何弹窗。Finder 和播放器可以先行打开文件。
    if (unclean && recoveryPreview != null && !inlineRecovery) {
      await reviewDraft(onProjectRecovery);
    }
    if (!_disposed && !_detached) {
      await _loadBatchQueueRecovery(onBatchRecovery);
    }
  }

  Future<bool> _openSession() async {
    var unclean = false;
    try {
      unclean = await _autosave.wasPreviousSessionUnclean();
      await _autosave.beginSession();
      final store = _autosave;
      final project = await store.load();
      if (store is FileProjectAutosaveStore) {
        final previous = await store.drafts();
        if (project != null) {
          final draft = await store.keepDraft();
          _drafts.add(draft);
          if (unclean) _draftModified = await draft.lastModified();
        }
        _drafts.addAll(previous);
      } else if (project != null) {
        _drafts.add(store);
      }
      if (unclean) _recoveryPreview = project;
      unawaited(_indexDrafts(_drafts.toList()));
      if (!_disposed && !_detached && _drafts.isNotEmpty) notifyListeners();
    } on Object {
      // 恢复目录不可用不影响播放，批量队列仍独立读取。
    }
    return unclean;
  }

  void postponeDraft() {
    _recoveryPreview = null;
    notifyListeners();
  }

  /// 只处理用户选中的旧草稿，不清除当前会话刚写入的另一份修改。
  Future<void> reviewDraft(HomeProjectRecoveryCallback review) async {
    if (_drafts.isEmpty || _reviewing || _disposed || _detached) return;
    _reviewing = true;
    final draft = _drafts.first;
    try {
      final project = recoveryPreview ?? await draft.load();
      _draftModified = draft is FileProjectAutosaveStore
          ? await draft.lastModified()
          : null;
      if (_disposed || _detached) return;
      if (project == null) throw const FormatException('无法读取字幕草稿');
      final decision = await review(project);
      if (_disposed || _detached) return;
      _recoveryPreview = null;
      if (decision == false) {
        await draft.clear();
      } else if (decision == true) {
        // 取回后不再弹出，保留唯一副本直到再次编辑或明确保存项目。
        _restoredDraft = draft;
        _restoredResult = project.result;
      }
      _drafts.remove(draft);
      if (decision == null) {
        _drafts.add(draft);
      } else {
        _draftMedia.remove(draft);
      }
    } on Object catch (error) {
      if (!_disposed) onError('处理字幕草稿失败：$error');
    } finally {
      _reviewing = false;
      if (!_disposed && !_detached) notifyListeners();
    }
  }

  Future<void> _loadBatchQueueRecovery(
    HomeBatchRecoveryCallback onBatchRecovery,
  ) async {
    if (_batchQueueRecoveryPromptShown || _disposed) return;
    final BatchQueueSnapshot? snapshot;
    try {
      snapshot = await _batchQueue.load();
    } on Object {
      return;
    }
    if (_disposed ||
        _detached ||
        snapshot == null ||
        !snapshot.hasRecoverableWork) {
      return;
    }
    _batchQueueRecoveryPromptShown = true;
    final int pendingCount = snapshot.items
        .where(
          (BatchItem item) =>
              item.status != BatchItemStatus.completed &&
              item.status != BatchItemStatus.translated &&
              item.status != BatchItemStatus.cancelled,
        )
        .length;
    final bool? decision = await onBatchRecovery(snapshot, pendingCount);
    if (_disposed || _detached) return;
    if (decision == true) {
      try {
        batch.restore(snapshot.items);
        onError('已恢复 ${snapshot.items.length} 个批量任务');
      } on Object catch (error) {
        onError('恢复批量任务失败：$error');
      }
      return;
    }
    if (decision == false) {
      batch.clear();
      try {
        await _batchQueue.clear();
      } on Object {
        // 用户已明确放弃；清理失败不阻塞主界面继续使用。
      }
    }
  }

  Future<void> clearPerformanceHistory() async {
    await _performanceWriteChain;
    await _performanceLog.clear();
    if (_disposed) return;
    _performanceHistory.clear();
    _performanceHistoryKeys.clear();
    notifyListeners();
  }

  void _onControllerChanged() {
    if (_detached || _disposed) return;
    final PerformanceReport? report = controller.performanceReport;
    if (report != null) _recordPerformance('file', report.toJson());
    final revision = controller.projectRevision;
    if (revision == _observedRevision) {
      if (!identical(_restoredResult, controller.result)) {
        _restoredDraft = null;
        _restoredResult = null;
      }
      return;
    }
    _observedRevision = revision;
    if (controller.result == null) return;
    // 在编辑通知时取快照。定时器触发时用户可能已在看另一部影片。
    final project = controller.projectSnapshot;
    if (_pendingProject != null &&
        _pendingProject!.mediaPath != project.mediaPath) {
      _flushAutosave();
    }
    _pendingProject = project;
    _pendingSource = _restoredDraft;
    if (_restoredDraft != null) _restoredResult = project.result;
    // 第一笔直接写，连续调整每 400 ms 合并一次，避免持续编辑时始终没有快照。
    if (_autosaveTimer == null) {
      _flushAutosave();
      _autosaveTimer = Timer(const Duration(milliseconds: 400), _flushAutosave);
    }
  }

  void _flushAutosave() {
    _autosaveTimer?.cancel();
    _autosaveTimer = null;
    final project = _pendingProject;
    if (project == null) return;
    _pendingProject = null;
    final restored = _pendingSource;
    _pendingSource = null;
    final opening = _sessionOpening;
    _autosaveWrites = _autosaveWrites
        .then((_) async {
          await opening;
          final store = _autosave;
          if (store is FileProjectAutosaveStore &&
              _savedProject != null &&
              _savedProject!.mediaPath != project.mediaPath) {
            final archived = await store.keepDraft();
            _drafts.add(archived);
            final path = _savedProject?.mediaPath;
            if (path != null) _draftMedia[archived] = path;
            _savedProject = null;
            if (!_disposed && !_detached) notifyListeners();
          }
          await store.save(project);
          _savedProject = project;
          if (restored != null && !identical(restored, store)) {
            await restored.clear();
          }
          if (identical(restored, _restoredDraft)) {
            _restoredDraft = null;
            _restoredResult = null;
          }
        })
        .catchError((Object error) {
          if (!_disposed) onError('自动保存失败，仍可手动保存项目：$error');
        });
  }

  /// 手动保存完成时只消费对应快照，保存对话框打开期间的新编辑仍要保留。
  Future<void> projectSaved(VsasrProject project) {
    bool matches(VsasrProject? value) =>
        value?.mediaPath == project.mediaPath &&
        identical(value?.result, project.result) &&
        identical(value?.config, project.config);
    final savingPending = matches(_pendingProject);
    if (savingPending) {
      _pendingProject = null;
      _pendingSource = null;
      _autosaveTimer?.cancel();
      _autosaveTimer = null;
    }
    final restored = identical(project.result, _restoredResult)
        ? _restoredDraft
        : null;
    _autosaveWrites = _autosaveWrites
        .then((_) async {
          // 保存的是最新编辑时，前一版可能还在队列中，不能让它成为过期草稿。
          if (matches(_savedProject) ||
              (savingPending &&
                  _savedProject?.mediaPath == project.mediaPath)) {
            await _autosave.clear();
            _savedProject = null;
          }
          if (restored != null) {
            await restored.clear();
            if (identical(restored, _restoredDraft)) {
              _restoredDraft = null;
              _restoredResult = null;
            }
          }
        })
        .catchError((Object error) {
          if (!_disposed) onError('项目已保存，清理旧草稿失败：$error');
        });
    return _autosaveWrites;
  }

  void _onBatchChanged() {
    if (_detached || _disposed) return;
    final bool wasRunning = _batchWasRunning;
    _batchWasRunning = batch.running;
    if (wasRunning && !batch.running) {
      final BatchPerformanceReport? report = batch.performanceReport;
      if (report != null) _recordPerformance('batch', report.toJson());
    }
    _batchQueueRequestedRevision++;
    _batchQueueFailureNotified = false;
    _batchQueueTimer?.cancel();
    _batchQueueTimer = Timer(const Duration(milliseconds: 400), () {
      _batchQueueTimer = null;
      unawaited(_flushBatchQueue());
    });
    notifyListeners();
  }

  void _onLiveChanged() {
    if (_detached || _disposed) return;
    final LiveController? currentLive = live;
    if (currentLive == null) return;
    final bool wasBusy = _liveWasBusy;
    _liveWasBusy = currentLive.busy;
    if (wasBusy && !currentLive.busy) {
      final LivePerformanceReport? report = currentLive.performanceReport;
      if (report != null) _recordPerformance('live', report.toJson());
    }
  }

  Future<void> _loadPerformanceHistory() async {
    try {
      final List<PerformanceLogEntry> entries = await _performanceLog.load();
      if (_disposed) return;
      _performanceHistory
        ..clear()
        ..addAll(entries.reversed);
      _performanceHistoryKeys
        ..clear()
        ..addAll(entries.map((PerformanceLogEntry entry) => entry.key));
      notifyListeners();
    } on Object {
      // 性能历史是辅助信息，损坏或不可写时不影响主流程。
    }
  }

  void _recordPerformance(String kind, Map<String, Object?> report) {
    final Object? rawGeneratedAt = report['generated_at'];
    if (rawGeneratedAt is! String) return;
    final DateTime? generatedAt = DateTime.tryParse(rawGeneratedAt);
    if (generatedAt == null) return;
    unawaited(
      _persistPerformance(
        PerformanceLogEntry(
          kind: kind,
          generatedAt: generatedAt,
          report: report,
        ),
      ),
    );
  }

  Future<void> _persistPerformance(PerformanceLogEntry entry) async {
    final Future<void>? loading = _performanceHistoryLoad;
    if (loading != null) await loading;
    if (_detached || _disposed || !_performanceHistoryKeys.add(entry.key)) {
      return;
    }
    final Future<void> previous = _performanceWriteChain;
    final Future<void> operation = previous.then<void>((_) async {
      if (_detached || _disposed) return;
      await _performanceLog.append(entry);
      if (_disposed) return;
      _performanceHistory.removeWhere(
        (PerformanceLogEntry item) => item.key == entry.key,
      );
      _performanceHistory.insert(0, entry);
      notifyListeners();
    });
    _performanceWriteChain = operation.catchError((Object _) {});
    try {
      await operation;
    } on Object {
      _performanceHistoryKeys.remove(entry.key);
    }
  }

  Future<void> _flushBatchQueue({bool force = false}) async {
    if ((!force && _detached) || (_disposed && !force)) return;
    final Future<void>? running = _batchQueueFuture;
    if (running != null) {
      try {
        await running;
      } on Object {
        // 另一个写入失败时，本次也按辅助持久化失败处理。
      }
      if (!force || _batchQueueRequestedRevision <= _batchQueueSavedRevision) {
        return;
      }
    }
    final int revision = _batchQueueRequestedRevision;
    if (revision <= _batchQueueSavedRevision) return;
    final BatchQueueSnapshot snapshot = BatchQueueSnapshot(items: batch.items);
    final Future<void> operation = _batchQueue.save(snapshot);
    _batchQueueFuture = operation;
    try {
      await operation;
      _batchQueueSavedRevision = revision;
    } on Object catch (error) {
      if (!_batchQueueFailureNotified) {
        _batchQueueFailureNotified = true;
        onError('批量任务自动保存失败：$error');
      }
    } finally {
      if (identical(_batchQueueFuture, operation)) _batchQueueFuture = null;
      if (!_detached &&
          !_disposed &&
          _batchQueueRequestedRevision > _batchQueueSavedRevision) {
        _batchQueueTimer?.cancel();
        _batchQueueTimer = Timer(const Duration(milliseconds: 400), () {
          _batchQueueTimer = null;
          unawaited(_flushBatchQueue());
        });
      }
    }
  }

  @override
  Future<AppExitResponse> didRequestAppExit() =>
      _exitRequest ??= _requestExit().whenComplete(() => _exitRequest = null);

  Future<AppExitResponse> _requestExit() async {
    // 只有批准退出后才结束会话。取消时保留监听、播放进度和异常恢复标记。
    try {
      if (!_detached && onConfirmExit != null && !await onConfirmExit!()) {
        return AppExitResponse.cancel;
      }
    } on Object catch (error) {
      if (!_disposed) onError('确认退出失败，已保留当前工程：$error');
      return AppExitResponse.cancel;
    }
    await endSession();
    return AppExitResponse.exit;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.detached) {
      unawaited(endSession());
    } else if (state == AppLifecycleState.resumed && _detached && !_disposed) {
      _detached = false;
      final closing = _closing;
      _closing = null;
      _sessionOpening = () async {
        await closing;
        try {
          await _autosave.beginSession();
        } on Object {
          // 会话标记写入失败不影响恢复播放。
        }
        return false;
      }();
    }
  }

  /// macOS 的退出请求可以等待异步写入。关窗、detached 和 dispose 共用同一轮收尾。
  Future<void> endSession() => _closing ??= _endSessionOnExit();

  Future<void> _endSessionOnExit() async {
    _detached = true;
    _batchQueueTimer?.cancel();
    _flushAutosave();
    final opening = _sessionOpening;
    try {
      await Future.wait<void>([
        if (onSavePlayback != null) onSavePlayback!(),
        _autosaveWrites,
        _flushBatchQueue(force: true),
      ]);
      if (opening != null) {
        await opening;
        await _autosave.endSession();
      }
    } on Object {
      // 无法完成收尾时保留标记，下次仍可恢复最后一次成功的写入。
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    unawaited(endSession());
    _disposed = true;
    controller.removeListener(_onControllerChanged);
    batch.removeListener(_onBatchChanged);
    live?.removeListener(_onLiveChanged);
    WidgetsBinding.instance.removeObserver(this);
    batch.dispose();
    super.dispose();
  }
}
