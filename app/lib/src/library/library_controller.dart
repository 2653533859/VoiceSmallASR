/// 媒体资料库的界面状态机。
///
/// 界面只跟这一个控制器打交道：打开/新建/刷新资料库、加入视频、删除条目、
/// 更新播放位置和字幕轨。所有落盘都交给 [MediaLibraryStore]，控制器只负责
/// 状态与错误收敛，便于 widget 测试注入替身。
library;

import 'dart:io';

import 'package:flutter/foundation.dart';

import 'package:vsasr_app/src/library/clip_exporter.dart';
import 'package:vsasr_app/src/library/cover_extractor.dart';
import 'package:vsasr_app/src/library/library_recents.dart';
import 'package:vsasr_app/src/library/media_duration_probe.dart';
import 'package:vsasr_app/src/library/media_library_item.dart';
import 'package:vsasr_app/src/library/media_library_store.dart';
import 'package:vsasr_app/src/library/trash.dart';
import 'package:vsasr_app/src/video/media_source.dart';
import 'package:vsasr_app/src/video/remote_source.dart';
import 'package:vsasr_app/src/video/watermark.dart';
import 'dart:async';

enum LibraryStatus { idle, loading, ready, error }

class LibraryController extends ChangeNotifier {
  LibraryController({
    MediaLibraryStore? store,
    CoverExtractor? coverExtractor,
    ClipExporter? clipExporter,
    MediaDurationProbe? durationProbe,
    this.recentsStore,
  }) : _store = store ?? const MediaLibraryStore(),
       _covers = coverExtractor ?? const NoopCoverExtractor(),
       _clips = clipExporter ?? const NoopClipExporter(),
       _durations = durationProbe ?? const NoopDurationProbe();
  final MediaLibraryStore _store;
  final CoverExtractor _covers;
  final ClipExporter _clips;
  final MediaDurationProbe _durations;

  /// 最近库列表的持久化。为空时不做记录（移动端/测试可不注入）。
  final LibraryRecentsStore? recentsStore;
  List<RecentLibraryEntry> _recentEntries = const <RecentLibraryEntry>[];

  /// 最近打开过的资料库，最近的在前。
  List<RecentLibraryEntry> get recents => _recentEntries;

  /// 重新读一遍最近列表（页面首次构建时调）。
  Future<void> loadRecents() async {
    final LibraryRecentsStore? store = recentsStore;
    if (store == null) return;
    final List<RecentLibraryEntry> entries = await store.load();
    if (_recentEntries.length == entries.length &&
        _sameEntries(_recentEntries, entries)) {
      return;
    }
    _recentEntries = entries;
    notifyListeners();
  }

  /// 把某条从最近列表里去掉（路径已经失效时用）。
  Future<void> forgetRecent(String path) async {
    final LibraryRecentsStore? store = recentsStore;
    if (store == null) return;
    _recentEntries = await store.forget(path);
    notifyListeners();
  }

  bool _sameEntries(
    List<RecentLibraryEntry> a,
    List<RecentLibraryEntry> b,
  ) {
    for (int i = 0; i < a.length; i++) {
      if (a[i].path != b[i].path || a[i].title != b[i].title) return false;
    }
    return true;
  }

  /// 给缺少封面的条目补抽一帧，返回实际补上的数量。
  ///
  /// 只处理"`coverFile` 为空、或记录的文件已不在磁盘"且有媒体路径的条目；
  /// 已有封面的一律不动。导入 Vimpo 资料库、或当初抽帧失败时会出现这种条目。
  Future<int> backfillCovers({
    Duration seekTo = const Duration(seconds: 10),
  }) async {
    final MediaLibrary? current = _library;
    if (current == null) return 0;
    final List<LibraryItem> candidates = <LibraryItem>[];
    for (final LibraryItem item in current.items) {
      if (await coverPathFor(item) != null) continue;
      final String? media = item.linkedVideo;
      if (media == null || media.isEmpty) continue;
      candidates.add(item);
    }
    int filled = 0;
    for (final LibraryItem item in candidates) {
      final Directory dir = _store.itemDirectory(current, item);
      final String? cover = await _covers.extractCover(
        videoPath: item.linkedVideo!,
        outputDirectory: dir.path,
        seekTo: seekTo,
      );
      if (cover == null) continue;
      final LibraryItem? updated = await _patchItem(
        current,
        item,
        (LibraryItem latest) => latest.copyWith(coverFile: cover),
      );
      if (updated == null) continue;
      filled++;
    }
    if (filled > 0) notifyListeners();
    return filled;
  }

  /// 给时长还是 0 的条目补探一次片长，返回实际补上的数量。
  ///
  /// 早期导入的条目从没探测过时长，影视墙卡片一直显示 `00:00`；打开资料库
  /// 后补跑一次即可自愈。探测不到（没有 ffmpeg、媒体不在）的条目保持原样。
  Future<int> backfillDurations() async {
    final MediaLibrary? current = _library;
    if (current == null) return 0;
    int filled = 0;
    for (final LibraryItem item in current.items) {
      if (item.duration > Duration.zero) continue;
      final String? media = item.linkedVideo;
      if (media == null || media.isEmpty) continue;
      final Duration? duration = await _durations.probe(media);
      if (duration == null || duration <= Duration.zero) continue;
      final LibraryItem? updated = await _patchItem(
        current,
        item,
        (LibraryItem latest) => latest.copyWith(duration: duration),
      );
      if (updated != null) filled++;
    }
    if (filled > 0) notifyListeners();
    return filled;
  }

  /// 把一处元数据补进条目：先读回磁盘上的最新副本再合并写回。
  ///
  /// 后台识别会绕过控制器直接往 item.json 并字幕轨，用内存里的旧副本整份
  /// 覆盖会把那些字幕轨抹掉，所以补封面、补时长都要走这里。
  Future<LibraryItem?> _patchItem(
    MediaLibrary library,
    LibraryItem item,
    LibraryItem Function(LibraryItem latest) patch,
  ) async {
    final Directory dir = _store.itemDirectory(library, item);
    final LibraryItem latest = await _store.readItemAt(dir.path) ?? item;
    try {
      final LibraryItem saved = await _store.saveItemAt(dir.path, patch(latest));
      _replaceItem(saved);
      return saved;
    } on Object {
      return null;
    }
  }

  /// 把某个片段导出成独立视频。
  ///
  /// [outputPath] 由调用方给定（通常是另存的对话框结果）；成功后把它写进片段的
  /// `label` 之外的元数据不做——导出物是用户的文件，不归资料库管。
  /// 失败返回 null，[error] 里给出原因。
  Future<String?> exportClip(
    String itemId,
    LibraryClip clip, {
    required String outputPath,
    ClipExportMode mode = ClipExportMode.accurate,
    WatermarkSettings watermark = const WatermarkSettings(),
    String watermarkFontFile = '',
  }) async {
    final LibraryItem? item = itemById(itemId);
    if (item == null) {
      _error = '找不到这个条目';
      notifyListeners();
      return null;
    }
    final String? media = item.linkedVideo;
    if (media == null || media.isEmpty) {
      _error = '原媒体缺失，先在条目详情里重新定位';
      notifyListeners();
      return null;
    }
    final String? exported = await _clips.export(
      videoPath: media,
      outputPath: outputPath,
      clip: clip,
      mode: mode,
      watermark: watermark,
      watermarkFontFile: watermarkFontFile,
    );
    if (exported == null) {
      _error = '片段导出失败';
      notifyListeners();
    }
    return exported;
  }

  /// 打开/新建成功后记一笔。
  Future<void> _rememberCurrent() async {
    final LibraryRecentsStore? store = recentsStore;
    final MediaLibrary? library = _library;
    if (store == null || library == null) return;
    _recentEntries = await store.remember(
      path: library.path,
      title: library.title,
    );
    notifyListeners();
  }

  LibraryStatus _status = LibraryStatus.idle;
  String? _error;
  MediaLibrary? _library;
  bool _busy = false;

  /// 当前占着 _guard 的那次操作；新来的调用等它结束，而不是被静默丢掉。
  Completer<void>? _busyGate;

  LibraryStatus get status => _status;
  String? get error => _error;
  MediaLibrary? get library => _library;
  bool get busy => _busy;

  /// 当前资料库的条目。未打开资料库时为空列表，界面按 [status] 区分空态。
  List<LibraryItem> get items => _library?.items ?? const <LibraryItem>[];

  String? get libraryPath => _library?.path;

  String? get libraryTitle => _library?.title;

  LibraryItem? itemById(String id) => _library?.itemById(id);

  /// 条目目录的绝对路径。未打开资料库或条目不存在时返回 null。
  String? itemDirectoryFor(String id) {
    final MediaLibrary? current = _library;
    final LibraryItem? item = current?.itemById(id);
    if (current == null || item == null) return null;
    return _store.itemDirectory(current, item).path;
  }

  /// 条目封面的绝对路径；没有封面或文件不存在时返回 null。
  Future<String?> coverPathFor(LibraryItem item) async {
    final MediaLibrary? current = _library;
    if (current == null) return null;
    return _store.coverPath(current, item);
  }

  /// 打开已有资料库。路径可以指向 `.vlib` 或 Vimpo 的 `.vimpo`。
  Future<void> open(String path) async {
    await _guard(() async {
      final MediaLibrary library = await _store.open(path);
      _library = library;
      _status = LibraryStatus.ready;
      await _refreshHoldFlags();
    });
    if (_status == LibraryStatus.ready) await _rememberCurrent();
  }

  /// 新建资料库并立即打开。
  Future<void> create(String path, {String? title}) async {
    await _guard(() async {
      final MediaLibrary library = await _store.create(path, title: title);
      _library = library;
      _status = LibraryStatus.ready;
      await _refreshHoldFlags();
    });
    if (_status == LibraryStatus.ready) await _rememberCurrent();
  }

  void close() {
    _library = null;
    _error = null;
    _status = LibraryStatus.idle;
    notifyListeners();
  }

  /// 重新扫描磁盘，反映外部（例如别的进程或 Vimpo）改动。
  Future<void> refresh() async {
    final MediaLibrary? current = _library;
    if (current == null) return;
    await _guard(() async {
      final List<LibraryItem> items = await _store.scanItems(current.directory);
      _library = MediaLibrary(
        directory: current.directory,
        manifest: current.manifest,
        items: items,
      );
      _status = LibraryStatus.ready;
      await _refreshHoldFlags();
    }, keepLibraryOnError: true);
  }

  /// 把一个本地视频加入资料库：建目录、探时长、抽封面、写 item.json。
  ///
  /// 返回写入后的条目；失败返回 null 并通过 [error] 暴露原因。
  Future<LibraryItem?> addVideo(
    String videoPath, {
    String? title,
    Duration? duration,
    Duration? coverSeekTo,
    RemoteSourceRef? remoteSource,
  }) async {
    final MediaLibrary? current = _library;
    if (current == null) {
      _error = '还没有打开资料库';
      _status = LibraryStatus.error;
      notifyListeners();
      return null;
    }
    LibraryItem? saved;
    await _guard(() async {
      final String id = LibraryItem.newId(
        '$videoPath@${DateTime.now().microsecondsSinceEpoch}',
      );
      // 时长要写进 item.json，影视墙卡片才不是恒为 00:00；探测不到保持 0。
      final Duration? probed = duration ?? await _durations.probe(videoPath);
      final LibraryItem draft = LibraryItem(
        id: id,
        title: title ?? LibraryItem.titleFromPath(videoPath),
        duration: probed ?? Duration.zero,
        createdAt: DateTime.now().toUtc(),
        linkedVideo: videoPath,
        mediaSignature: await LibraryItem.sampleMedia(videoPath),
        remoteSource: remoteSource,
      );
      final LibraryItem written = await _store.saveItem(current, draft);
      final Directory itemDirectory = _store.itemDirectory(current, written);
      final String? cover = await _covers.extractCover(
        videoPath: videoPath,
        outputDirectory: itemDirectory.path,
        seekTo: coverSeekTo ?? coverSeekFor(probed),
      );
      final LibraryItem finalItem = cover == null
          ? written
          : written.copyWith(coverFile: cover);
      saved = cover == null
          ? finalItem
          : await _store.saveItem(current, finalItem);
      _replaceItem(saved!);
      _holdsVideo[saved!.id] = false;
      _status = LibraryStatus.ready;
    }, keepLibraryOnError: true);
    return saved;
  }

  bool get canTrash => _store.trash.supported;

  /// 在同一次库操作内重新核对筛选时的目录和原片，最后一次性更新列表。
  /// 仅使用可恢复的废纸篓，跳过已找回、重新关联或仍保存视频的条目。
  Future<Set<String>> removeMissingItems(
    Iterable<({String id, String directory, String path})> entries, {
    required Future<bool> Function(String) fileExists,
  }) async {
    final removed = <String>{};
    if (!canTrash || _library == null) return removed;
    await _guard(() async {
      final current = _library;
      if (current == null) return;
      final items = {
        for (final item in current.items)
          _store.itemDirectory(current, item).path: item,
      };
      for (final entry in entries) {
        final directory = entry.directory;
        if (items[directory]?.id != entry.id || removed.contains(directory)) {
          continue;
        }
        try {
          if (await FileSystemEntity.isLink(directory)) continue;
          final item = await _store.readItemAt(directory);
          if (item == null || item.id != entry.id) continue;
          final path = item.isMediaMissing ? directory : item.linkedVideo!;
          if (path != entry.path ||
              isNetworkMediaSource(path) ||
              !item.isMediaMissing && await fileExists(path) ||
              await _store.itemHoldsVideoFile(current, item)) {
            continue;
          }
          final result = await _store.removeItem(current, item);
          if (result.isGone) {
            _holdsVideo.remove(item.id);
            removed.add(directory);
          }
        } on FileSystemException {
          // 一项不可访问时保留该项，其余条目继续。
        } on FormatException {
          // 目录已变化或不在库内。
        }
      }
      if (removed.isNotEmpty) {
        _library = MediaLibrary(
          directory: current.directory,
          manifest: current.manifest,
          items: current.items
              .where(
                (item) =>
                    !removed.contains(_store.itemDirectory(current, item).path),
              )
              .toList(growable: false),
        );
      }
      _status = LibraryStatus.ready;
    }, keepLibraryOnError: true);
    return removed;
  }

  /// 删除条目。
  ///
  /// 默认移到废纸篓（[permanent] 为假）；返回实际结果，界面据此提示。
  /// 没有废纸篓的平台返回 [TrashOutcome.unsupported] 且不删任何东西。
  Future<TrashResult?> removeItem(String id, {bool permanent = false}) async {
    final MediaLibrary? current = _library;
    final LibraryItem? item = current?.itemById(id);
    if (current == null || item == null) return null;
    TrashResult? result;
    await _guard(() async {
      result = await _store.removeItem(current, item, permanent: permanent);
      if (result?.isGone ?? false) {
        _holdsVideo.remove(id);
        _library = MediaLibrary(
          directory: current.directory,
          manifest: current.manifest,
          items: current.items
              .where((LibraryItem entry) => entry.id != id)
              .toList(growable: false),
        );
      }
      _status = LibraryStatus.ready;
    }, keepLibraryOnError: true);
    return result;
  }

  /// 条目目录里是否自带视频文件（拷贝入库，区别于只记路径的链接入库）。
  ///
  /// 在资料库变更时一次性算好（见 [_refreshHoldFlags]），删除确认里同步取用：
  /// 弹窗前再扫一次目录会让点击有可感知的延迟，而这个标志在一次会话里几乎不变。
  bool holdsVideoFile(String id) => _holdsVideo[id] ?? false;

  final Map<String, bool> _holdsVideo = <String, bool>{};

  Future<void> _refreshHoldFlags() async {
    _holdsVideo.clear();
    final MediaLibrary? current = _library;
    if (current == null) return;
    for (final LibraryItem item in current.items) {
      _holdsVideo[item.id] = await _store.itemHoldsVideoFile(current, item);
    }
  }

  /// 更新播放位置。高频调用，因此只在秒级变化时才通知界面。
  Future<void> setPlaybackPosition(String id, Duration position) async {
    await _updateItem(id, (LibraryItem item) {
      if (_sameSecond(item.playbackPosition, position)) return null;
      return item.copyWith(playbackPosition: position);
    });
  }

  /// 新增或替换一条字幕轨（按文件名匹配）。
  Future<void> upsertSubtitleTrack(
    String id,
    LibrarySubtitleTrack track,
  ) async {
    await _updateItem(id, (LibraryItem item) {
      final List<LibrarySubtitleTrack> next = <LibrarySubtitleTrack>[
        for (final LibrarySubtitleTrack entry in item.subtitles)
          if (entry.fileName != track.fileName) entry,
        track,
      ];
      return item.copyWith(subtitles: next);
    });
  }

  /// 追加一个片段（入出点标记的结果）。
  ///
  /// 起点相同的片段视为同一个，会被替换掉，避免连点"存为片段"堆出重复项。
  Future<void> addClip(String id, LibraryClip clip) async {
    await _updateItem(id, (LibraryItem item) {
      final List<LibraryClip> next = <LibraryClip>[
        for (final LibraryClip entry in item.clips)
          if (entry.start != clip.start) entry,
        clip,
      ];
      next.sort((LibraryClip a, LibraryClip b) => a.start.compareTo(b.start));
      return item.copyWith(clips: next);
    });
  }

  /// 重新定位缺失的媒体。
  Future<void> relinkMedia(
    String id,
    String videoPath, {
    String? expectedDirectory,
    String? expectedPath,
    String? expectedSignature,
    Duration? duration,
  }) async {
    await _guard(() async {
      final current = _library;
      final directory = itemDirectoryFor(id);
      if (current == null ||
          directory == null ||
          (expectedDirectory != null && expectedDirectory != directory)) {
        throw StateError('原条目已发生变化，请刷新后重试');
      }
      final signature = await LibraryItem.sampleMedia(videoPath);
      if (expectedSignature != null && signature != expectedSignature) {
        throw StateError('所选文件已被移动或更改，请重新选择');
      }
      final updated = await _store.relinkMediaAt(
        directory,
        id: id,
        videoPath: videoPath,
        expectedPath: expectedPath,
        signature: signature,
        duration: duration,
      );
      _replaceItem(updated);
      _holdsVideo[id] = await _store.itemHoldsVideoFile(current, updated);
      _status = LibraryStatus.ready;
    }, keepLibraryOnError: true);
  }

  /// 记录（或更新）条目的网页来源与直链。
  ///
  /// 传 [ref] 为 null 表示清掉来源。直链每次联网补画面成功都会变，
  /// 因此这里不做「只在变化时写盘」以外的优化——它本来就只在用户主动
  /// 补画面时才被调用。
  Future<void> setRemoteSource(String id, RemoteSourceRef? ref) async {
    await _updateItem(id, (LibraryItem item) {
      if (ref == null) {
        return item.remoteSource == null
            ? null
            : item.copyWith(clearRemoteSource: true);
      }
      if (item.remoteSource == ref) return null;
      return item.copyWith(remoteSource: ref);
    });
  }

  Future<void> _updateItem(
    String id,
    LibraryItem? Function(LibraryItem item) transform,
  ) async {
    await _guard(() async {
      // 排队期间别人可能已经改过这个条目，快照要等拿到门之后再取，
      // 否则后写的会用旧快照覆盖前一次改动。
      final MediaLibrary? current = _library;
      final LibraryItem? item = current?.itemById(id);
      if (current == null || item == null) return;
      final LibraryItem? next = transform(item);
      if (next == null) return;
      await _store.saveItem(current, next);
      _replaceItem(next);
      _status = LibraryStatus.ready;
    }, keepLibraryOnError: true, silent: true);
  }

  void _replaceItem(LibraryItem item) {
    final MediaLibrary? current = _library;
    if (current == null) return;
    final List<LibraryItem> next = current.items
        .map((LibraryItem entry) => entry.id == item.id ? item : entry)
        .toList(growable: false);
    final bool known = current.items.any(
      (LibraryItem entry) => entry.id == item.id,
    );
    _library = MediaLibrary(
      directory: current.directory,
      manifest: current.manifest,
      items: known ? next : <LibraryItem>[...next, item],
    );
  }

  Future<void> _guard(
    Future<void> Function() body, {
    bool keepLibraryOnError = false,
    bool silent = false,
  }) async {
    // 以前是「忙就直接丢」，播放位置这类高频写入会被静默吞掉。改成排队等前一次跑完。
    // 注意：body 里不能再调用任何经过 _guard 的方法，否则会死锁。
    while (_busy) {
      final Completer<void>? gate = _busyGate;
      if (gate == null) break;
      await gate.future;
    }
    _busy = true;
    final Completer<void> done = Completer<void>();
    _busyGate = done;
    if (!silent) {
      _status = LibraryStatus.loading;
      _error = null;
      notifyListeners();
    }
    try {
      await body();
      _error = null;
    } on Object catch (error) {
      _error = _describe(error);
      _status = LibraryStatus.error;
      if (!keepLibraryOnError) _library = null;
    } finally {
      _busy = false;
      if (_status == LibraryStatus.loading) _status = LibraryStatus.idle;
      // 先清门闩再放行：等的人醒来时 _busy 已经是 false，可以立刻接手。
      _busyGate = null;
      done.complete();
      notifyListeners();
    }
  }

  static bool _sameSecond(Duration a, Duration b) =>
      a.inSeconds == b.inSeconds;

  static String _describe(Object error) {
    if (error is FormatException) return error.message;
    if (error is FileSystemException) {
      return '文件操作失败：${error.message}';
    }
    return '资料库操作失败：$error';
  }
}
