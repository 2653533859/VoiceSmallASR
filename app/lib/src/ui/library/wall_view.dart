/// 媒体资料库网格主视图（对齐 Vimpo WallView 规范）。
library;

import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:vsasr_app/src/ui/library/direct_thumbnail_cache.dart';
import 'package:vsasr_app/src/ui/library/media_item_record.dart';
import 'package:vsasr_app/src/ui/library/media_library_card.dart';
import 'package:vsasr_app/src/ui/app.dart';
import 'package:vsasr_app/src/settings/ui_strings.dart';
import 'package:vsasr_app/src/ui/player/player_open_view.dart';
import 'package:vsasr_app/src/library/watch_history.dart';
import 'package:path/path.dart' as p;

import 'package:vsasr_app/src/ui/theme/studio_theme.dart';

const double kWallGridPadding = 20;
const double kWallGridSpacing = 16;
const double kWallMinCardWidth = 204;

int wallColumnCount(double width) {
  if (!width.isFinite) return 3;
  return ((width - kWallGridPadding * 2 + kWallGridSpacing) /
          (kWallMinCardWidth + kWallGridSpacing))
      .floor()
      .clamp(1, 8);
}

enum WallSection {
  library('片库'),
  resume('继续观看'),
  recent('最近播放'),
  favorites('我的收藏');

  const WallSection(this.label);
  final String label;
}

class WallView extends StatefulWidget {
  const WallView({
    super.key,
    required this.items,
    required this.onOpenMedia,
    required this.onImportMedia,
    required this.onOpenProject,
    required this.onOpenBatch,
    this.showStart = true,
    this.onPlayLocal,
    this.onPlayStream,
    this.openFileFocus,
    this.openUrlFocus,
    this.onModels,
    this.modelReady = true,
    this.onPasteLink,
    this.onDropMedia,
    this.onDeleteMedia,
    this.onRemoveMissing,
    this.libraryTitle = '全部影片',
    this.showActions = true,
    this.extraActions,
    this.recoveryNotice,
    this.onOpenDrafts,
    this.history = const {},
    this.directThumbnails,
    this.captions = const {},
    this.section = WallSection.library,
    this.listView = false,
    this.onSection,
    this.onLayout,
    this.onFavorite,
    this.onRecognize,
    this.onForget,
    this.onRestart,
    this.onPlayQueue,
    this.onRelocate,
    this.onRetry,
    this.onReadSubtitles,
    this.missingFiles = const {},
    this.searchFocus,
  });

  final Map<String, WatchEntry> history;
  final DirectThumbnailCache? directThumbnails;
  final Map<String, SubtitleAvailability> captions;
  final WallSection section;
  final bool listView;
  final ValueChanged<WallSection>? onSection;
  final VoidCallback? onLayout;
  final ValueChanged<MediaItemRecord>? onFavorite;
  final ValueChanged<MediaItemRecord>? onRecognize;
  final ValueChanged<MediaItemRecord>? onForget;
  final ValueChanged<MediaItemRecord>? onRestart;
  final ValueChanged<MediaItemRecord>? onRelocate;
  final ValueChanged<MediaItemRecord>? onRetry;
  final ValueChanged<MediaItemRecord>? onReadSubtitles;

  /// 缺失的直接播放路径，值表示是否仍有本机字幕缓存。
  final Map<String, bool> missingFiles;
  final FocusNode? searchFocus;

  /// 点击时取当前筛选、排序后的快照，后续观看记录变化不改变队列顺序。
  final void Function(
    MediaItemRecord item, {
    required List<MediaItemRecord> queue,
    required bool restart,
  })?
  onPlayQueue;
  final List<MediaItemRecord> items;
  final ValueChanged<MediaItemRecord> onOpenMedia;
  final VoidCallback onImportMedia;

  /// 仅在全部影片展示启动页与最近一次续播，避免本地影片页混入临时记录。
  final bool showStart;
  final VoidCallback? onPlayLocal;
  final VoidCallback? onPlayStream;
  final FocusNode? openFileFocus;
  final FocusNode? openUrlFocus;
  final VoidCallback? onModels;
  final bool modelReady;
  final VoidCallback onOpenProject;
  final VoidCallback onOpenBatch;
  final ValueChanged<String>? onPasteLink;

  /// 把本地文件拖进影视墙后的回调，参数是拖入的路径列表（未按格式过滤，
  /// 由外层决定哪些能导入）。为空表示不接受拖放。
  final ValueChanged<List<String>>? onDropMedia;

  /// 卡片右键 / 长按菜单里「移到废纸篓」的回调；为空时菜单不出现该项。
  /// 确认、废纸篓与刷新都由外层负责，影视墙只负责转发是哪个条目。
  final ValueChanged<MediaItemRecord>? onDeleteMedia;

  /// 返回已经移除的 watchKey，取消或未成功的条目保留选中状态。
  final Future<Set<String>> Function(List<MediaItemRecord>)? onRemoveMissing;
  final String libraryTitle;
  final bool showActions;
  final List<Widget>? extraActions;
  final Widget? recoveryNotice;
  final VoidCallback? onOpenDrafts;
  @override
  State<WallView> createState() => _WallViewState();
}

enum _WallSubtitleFilter {
  all('全部'),
  none('待识别'),
  original('原文字幕'),
  bilingual('双语字幕'),
  missing('文件失效');

  const _WallSubtitleFilter(this.label);
  final String label;
}

enum WallSortOrder {
  newestFirst('最新添加'),
  oldestFirst('最早添加'),
  titleAsc('名称 A-Z'),
  durationDesc('时长最长');

  const WallSortOrder(this.label);
  final String label;
}

class _WallViewState extends State<WallView> {
  late final TextEditingController _linkController = TextEditingController();
  late final TextEditingController _searchController = TextEditingController();
  _WallSubtitleFilter _filter = _WallSubtitleFilter.all;
  WallSortOrder _sortOrder = WallSortOrder.newestFirst;
  final _returnFocus = FocusNode(debugLabel: '返回上次播放的条目');
  String? _returnKey;
  final _missingFocus = FocusNode(debugLabel: '失效影片选择');
  final _selectedMissing = <String>{};
  bool _removing = false;

  // 只在当前窗口保留浏览条件。影视库和分类各自使用独立的键。
  @override
  void initState() {
    super.initState();
    if (widget.key == null) return;
    final saved = PageStorage.maybeOf(context)
        ?.readState(context, identifier: widget.key);
    if (saved case (
      String query,
      _WallSubtitleFilter filter,
      WallSortOrder order,
    )) {
      _searchController.text = query;
      _filter = filter;
      _sortOrder = order;
    }
    final storage = PageStorage.maybeOf(context);
    final id = (widget.key, 'playing');
    final played = storage?.readState(context, identifier: id);
    if (played is String) {
      storage?.writeState(context, null, identifier: id);
      _returnKey = played;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            _returnFocus.context != null &&
            ModalRoute.isCurrentOf(context) != false) {
          _returnFocus.requestFocus();
        }
      });
    }
  }

  @override
  void didUpdateWidget(WallView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_selectedMissing.isEmpty) return;
    if (widget.section != oldWidget.section || widget.onRemoveMissing == null) {
      _selectedMissing.clear();
      return;
    }
    // 重新接入外置盘后，已找回的影片即使再次离线也须重新勾选。
    _selectedMissing.retainAll({
      for (final item in widget.items)
        if (item.missing) item.watchKey,
      ...widget.missingFiles.keys,
    });
  }

  void _changeFilters(VoidCallback update) {
    if (_scroll.hasClients) _scroll.jumpTo(0);
    final previous = _filter;
    setState(() {
      update();
      _selectedMissing.clear();
    });
    if (previous != _filter && _filter == _WallSubtitleFilter.missing) {
      _missingFocus.requestFocus();
    }
    if (widget.key == null) return;
    PageStorage.maybeOf(context)?.writeState(context, (
      _searchController.text,
      _filter,
      _sortOrder,
    ), identifier: widget.key);
  }

  /// 是否有文件正拖在影视墙上方：为真时铺一层「松开导入」的提示。
  final _scroll = ScrollController();
  // 横屏搜索栏会在标题行和独立行之间移动，保留输入连接和光标。
  final _mobileFilters = GlobalKey();
  bool _dragging = false;

  /// 粘贴快捷键的平台写法：macOS 是 ⌘V，Windows/Linux 是 Ctrl+V，手机没有快捷键。
  static String get _pasteShortcut => switch (defaultTargetPlatform) {
    TargetPlatform.macOS => '⌘V ',
    TargetPlatform.windows || TargetPlatform.linux => 'Ctrl+V ',
    _ => '',
  };

  @override
  void dispose() {
    _scroll.dispose();
    _linkController.dispose();
    _searchController.dispose();
    _returnFocus.dispose();
    _missingFocus.dispose();
    super.dispose();
  }

  bool _showTools = false;

  List<MediaItemRecord> _collection(WallSection section) {
    final library = [
      for (final item in widget.items)
        if (widget.captions[item.watchKey] case final info?)
          item.copyWith(availability: info)
        else
          item,
    ];
    if (section == WallSection.library) return library;
    final records = {for (final item in library) item.watchKey: item};
    final items = <MediaItemRecord>[];
    for (final entry in widget.history.entries) {
      final watch = entry.value;
      if (section == WallSection.resume && !watch.resumable ||
          section == WallSection.recent && watch.playedAt == 0 ||
          section == WallSection.favorites && !watch.favorite) {
        continue;
      }
      final item = records[entry.key];
      if (item != null) {
        items.add(
          watch.duration > Duration.zero
              ? item.copyWith(duration: watch.duration)
              : item,
        );
      } else if (watch.direct) {
        final captions =
            widget.captions[entry.key] ?? SubtitleAvailability.unknown;
        items.add(
          MediaItemRecord(
            id: entry.key,
            title: p.basename(entry.key),
            mediaPath: entry.key,
            duration: watch.duration,
            resolution: '本地',
            mediaSignature: watch.mediaSignature,
            availability: captions,
            subtitleState: captions.state,
            lineCount: captions.lines,
            spokenLanguage: captions.language,
            targetLanguage: captions.target,
            taskPhase: widget.missingFiles.containsKey(entry.key)
                ? MediaTaskPhase.missing
                : MediaTaskPhase.idle,
          ),
        );
      }
    }
    items.sort(
      (a, b) => widget.history[b.watchKey]!.playedAt.compareTo(
        widget.history[a.watchKey]!.playedAt,
      ),
    );
    return items;
  }

  List<MediaItemRecord> _filteredItems(List<MediaItemRecord> collection) {
    final String q = _searchController.text.trim().toLowerCase();
    final List<MediaItemRecord> filtered = collection.where((
      MediaItemRecord item,
    ) {
      if (q.isNotEmpty &&
          !item.title.toLowerCase().contains(q) &&
          !p.basename(item.mediaPath).toLowerCase().contains(q)) {
        return false;
      }
      return switch (_filter) {
        _WallSubtitleFilter.all => true,
        _WallSubtitleFilter.missing => item.missing,
        _WallSubtitleFilter.none => item.awaitingRecognition,
        _WallSubtitleFilter.original =>
          item.subtitleState == SubtitleState.recognizedOnly ||
              item.subtitleState == SubtitleState.embeddedOnly,
        _WallSubtitleFilter.bilingual =>
          item.subtitleState == SubtitleState.bilingual,
      };
    }).toList();

    if (widget.section == WallSection.recent ||
        widget.section == WallSection.resume) {
      return filtered;
    }
    filtered.sort((MediaItemRecord a, MediaItemRecord b) {
      switch (_sortOrder) {
        case WallSortOrder.newestFirst:
          final DateTime? left = a.createdAt;
          final DateTime? right = b.createdAt;
          if (left == null && right == null) return 0;
          if (left == null) return 1;
          if (right == null) return -1;
          return right.compareTo(left);
        case WallSortOrder.oldestFirst:
          final DateTime? left = a.createdAt;
          final DateTime? right = b.createdAt;
          if (left == null && right == null) return 0;
          if (left == null) return 1;
          if (right == null) return -1;
          return left.compareTo(right);
        case WallSortOrder.titleAsc:
          return a.title.toLowerCase().compareTo(b.title.toLowerCase());
        case WallSortOrder.durationDesc:
          return b.duration.compareTo(a.duration);
      }
    });
    return filtered;
  }

  void _handleLinkSubmit(String url) {
    final String trimmed = url.trim();
    if (trimmed.isEmpty) return;
    widget.onPasteLink?.call(trimmed);
    _linkController.clear();
  }

  void _handleDrop(DropDoneDetails details) {
    setState(() => _dragging = false);
    final List<String> paths = <String>[
      for (final file in details.files)
        if (file.path.trim().isNotEmpty) file.path,
    ];
    if (paths.isNotEmpty) widget.onDropMedia?.call(paths);
  }

  @override
  Widget build(BuildContext context) {
    AppThemeScope.maybeOf(context);
    final Widget content = _buildContent(context);
    if (widget.onDropMedia == null) return content;
    return DropTarget(
      onDragEntered: (_) => setState(() => _dragging = true),
      onDragExited: (_) => setState(() => _dragging = false),
      onDragDone: _handleDrop,
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          content,
          if (_dragging)
            Positioned.fill(child: IgnorePointer(child: _buildDropOverlay())),
        ],
      ),
    );
  }

  /// 拖放悬停时的提示层。
  Widget _buildDropOverlay() {
    return Container(
      key: const Key('wallDropOverlay'),
      margin: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: StudioColors.primary.withValues(alpha: 0.10),
        border: Border.all(color: StudioColors.primary, width: 2),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(
              CupertinoIcons.arrow_down_circle,
              size: 40,
              color: StudioColors.primary,
            ),
            const SizedBox(height: 10),
            Text(
              '松开即可导入到当前影视库',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: StudioColors.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _toolsButton(bool selected) => IconButton(
    tooltip: '链接与工具',
    onPressed: () => setState(() => _showTools = !_showTools),
    icon: Icon(
      CupertinoIcons.slider_horizontal_3,
      semanticLabel: '链接与工具',
      size: 17,
      color: selected ? StudioColors.primary : StudioColors.textSecondary,
    ),
  );

  Widget _mobileToolbar({
    required bool welcome,
    required bool showTitle,
    required bool showImport,
    Widget? filters,
  }) {
    final title = widget.section == WallSection.library
        ? widget.showStart
              ? '影视库'
              : widget.libraryTitle
        : widget.section.label;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 6, 4, 6),
      child: Row(
        children: [
          if (showTitle)
            Expanded(
              flex: filters == null ? 1 : 2,
              child: Align(
                alignment: Alignment.centerLeft,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    context.ui(title),
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      color: StudioColors.textPrimary,
                    ),
                  ),
                ),
              ),
            ),
          if (filters != null) ...[
            Expanded(flex: 6, child: filters),
            const SizedBox(width: 6),
          ],
          if (!welcome && widget.onPlayLocal != null)
            TextButton.icon(
              key: const Key('libraryPlayLocal'),
              onPressed: widget.onPlayLocal,
              focusNode: widget.openFileFocus,
              style: TextButton.styleFrom(
                foregroundColor: StudioColors.primaryBright,
                minimumSize: const Size(48, 44),
                padding: const EdgeInsets.symmetric(horizontal: 8),
              ),
              icon: const Icon(CupertinoIcons.folder_open, size: 19),
              label: Text(context.ui('打开')),
            ),
          if (showImport)
            IconButton.filledTonal(
              key: const Key('pickAudioFile'),
              tooltip: context.ui('加入影视库'),
              onPressed: widget.onImportMedia,
              icon: const Icon(CupertinoIcons.plus, size: 22),
            ),
          PopupMenuButton<VoidCallback>(
            key: const Key('wallMobileMenu'),
            tooltip: context.ui('更多'),
            onSelected: (action) => action(),
            icon: const Icon(CupertinoIcons.ellipsis_circle, size: 22),
            itemBuilder: (context) => [
              if (!welcome && widget.onPlayStream != null)
                PopupMenuItem(
                  key: const Key('libraryPlayStream'),
                  value: widget.onPlayStream,
                  child: Text(context.ui('打开网址')),
                ),
              if (widget.onOpenDrafts != null)
                PopupMenuItem(
                  key: const Key('wallOpenDrafts'),
                  value: widget.onOpenDrafts,
                  child: const Text('字幕草稿'),
                ),
              CheckedPopupMenuItem(
                checked: _showTools,
                value: () => setState(() => _showTools = !_showTools),
                child: const Text('链接与工具'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _toolbar({
    required bool welcome,
    required bool showImport,
    Widget? filters,
  }) => LayoutBuilder(
    builder: (context, box) {
      final compact = box.maxWidth < 515;
      final mac = defaultTargetPlatform == TargetPlatform.macOS;
      final fullLabels = filters == null
          ? box.maxWidth > 385
          : box.maxWidth >= 800;
      Widget open(
        IconData icon,
        String label,
        String keys,
        String key,
        VoidCallback? onPressed, {
        bool primary = false,
      }) {
        if (filters != null && !primary && box.maxWidth < 730) {
          return IconButton(
            key: Key(key),
            focusNode: widget.openUrlFocus,
            tooltip: '$label ($keys)',
            onPressed: onPressed,
            icon: Icon(icon, size: 17, semanticLabel: label),
          );
        }
        final shape = RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
        );
        final style = TextButton.styleFrom(
          shape: shape,
          foregroundColor: primary
              ? StudioColors.onPrimary
              : StudioColors.textPrimary,
          backgroundColor: primary
              ? StudioColors.primary
              : StudioColors.surfaceSubtle,
          minimumSize: const Size(32, 32),
          padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 12),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        );
        return Tooltip(
          message: '$label ($keys)',
          child: TextButton.icon(
            key: Key(key),
            focusNode: primary ? widget.openFileFocus : widget.openUrlFocus,
            onPressed: onPressed,
            style: style,
            icon: Icon(icon, size: 16),
            label: Text(
              label,
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        );
      }

      final hasActions =
          widget.onPlayLocal != null || widget.onPlayStream != null;
      return Padding(
        padding: EdgeInsets.fromLTRB(
          compact ? 12 : 20,
          11,
          compact ? 8 : 14,
          9,
        ),
        child: Row(
          children: [
            if (!welcome && hasActions)
              Flexible(
                // 同行时两个打开入口按内容占宽，余下空间交给搜索栏。
                flex: mac && filters != null ? 0 : 1,
                fit: filters == null ? FlexFit.tight : FlexFit.loose,
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      if (widget.onPlayLocal != null)
                        open(
                          CupertinoIcons.folder_open,
                          context.ui('打开文件播放'),
                          mac ? '⌘O' : 'Ctrl+O',
                          'libraryPlayLocal',
                          widget.onPlayLocal,
                          primary: true,
                        ),
                      if (widget.onPlayStream != null) ...[
                        const SizedBox(width: 8),
                        open(
                          CupertinoIcons.globe,
                          context.ui('打开网址'),
                          mac ? '⇧⌘O' : 'Ctrl+Shift+O',
                          'libraryPlayStream',
                          widget.onPlayStream,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            if (!welcome && !hasActions && widget.onSection != null)
              Expanded(child: Text(widget.section.label)),
            if (welcome || !hasActions && widget.onSection == null)
              const Spacer()
            else if (hasActions)
              const SizedBox(width: 6),
            if (filters != null) Expanded(flex: 2, child: filters),
            if (widget.onOpenDrafts != null)
              if ((box.maxWidth > 580 && filters == null) || welcome)
                TextButton.icon(
                  key: const Key('wallOpenDrafts'),
                  onPressed: widget.onOpenDrafts,
                  icon: const Icon(CupertinoIcons.doc_text, size: 15),
                  label: const Text('字幕草稿'),
                )
              else
                IconButton(
                  key: const Key('wallOpenDrafts'),
                  tooltip: '字幕草稿',
                  onPressed: widget.onOpenDrafts,
                  icon: const Icon(
                    CupertinoIcons.doc_text,
                    size: 17,
                    semanticLabel: '字幕草稿',
                  ),
                ),
            if (showImport) ...[
              if (fullLabels)
                Tooltip(
                  message: context.ui('加入影视库，集中管理影片、字幕和片段'),
                  child: TextButton.icon(
                    key: const Key('pickAudioFile'),
                    onPressed: widget.onImportMedia,
                    icon: const Icon(CupertinoIcons.plus, size: 15),
                    label: Text(context.ui('加入影视库')),
                  ),
                )
              else
                IconButton(
                  key: const Key('pickAudioFile'),
                  tooltip: context.ui('加入影视库'),
                  onPressed: widget.onImportMedia,
                  icon: Icon(
                    CupertinoIcons.plus,
                    size: 17,
                    semanticLabel: context.ui('加入影视库'),
                  ),
                ),
            ],
            if (welcome || box.maxWidth > 310 || !hasActions)
              _toolsButton(_showTools),
          ],
        ),
      );
    },
  );

  void _play(
    MediaItemRecord item,
    List<MediaItemRecord> visible, {
    bool restart = false,
  }) {
    if (widget.key != null && !item.missing) {
      PageStorage.maybeOf(context)?.writeState(
        context,
        item.watchKey,
        identifier: (widget.key, 'playing'),
      );
    }
    // 用当前可见顺序建立快照，不让已失效的条目阻断上一项、下一项。
    visible = visible.where((entry) => !entry.missing).toList(growable: false);
    final playQueue = widget.onPlayQueue;
    // 首页续播也可能是未入库的本地文件，此时只打开这一部。
    if (playQueue != null &&
        visible.length > 1 &&
        visible.any((candidate) => candidate.watchKey == item.watchKey)) {
      playQueue(item, queue: List.unmodifiable(visible), restart: restart);
    } else if (restart) {
      widget.onRestart?.call(item);
    } else {
      widget.onOpenMedia(item);
    }
  }

  void _selectAllMissing(List<MediaItemRecord> visible, bool select) {
    _missingFocus.requestFocus();
    setState(() {
      _selectedMissing.clear();
      if (select) _selectedMissing.addAll(visible.map((item) => item.watchKey));
    });
  }

  Future<void> _removeMissing(List<MediaItemRecord> selected) async {
    if (_removing || selected.isEmpty) return;
    setState(() => _removing = true);
    try {
      final removed = await widget.onRemoveMissing!(selected);
      if (mounted) _selectedMissing.removeAll(removed);
    } finally {
      if (mounted) setState(() => _removing = false);
    }
  }

  Widget _missingActions(
    List<MediaItemRecord> visible,
    List<MediaItemRecord> selected,
    double margin,
  ) {
    final all = selected.length == visible.length;
    final label = switch (widget.section) {
      WallSection.library => '删除所选',
      WallSection.favorites => '取消收藏',
      _ => '移除播放记录',
    };
    return Padding(
      padding: EdgeInsets.fromLTRB(margin, 0, margin, 6),
      child: Row(
        children: [
          TextButton.icon(
            key: const Key('wallSelectAllMissing'),
            onPressed: _removing
                ? null
                : () => _selectAllMissing(visible, !all),
            icon: Icon(
              all
                  ? Icons.check_box
                  : selected.isEmpty
                  ? Icons.check_box_outline_blank
                  : Icons.indeterminate_check_box,
              size: 18,
            ),
            label: Text(all ? '取消全选' : '全选'),
          ),
          Expanded(
            child: Text(
              '已选 ${selected.length} / ${visible.length}',
              style: TextStyle(fontSize: 12, color: StudioColors.textSecondary),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          TextButton.icon(
            key: const Key('wallRemoveMissing'),
            style: TextButton.styleFrom(foregroundColor: StudioColors.error),
            onPressed: _removing || selected.isEmpty
                ? null
                : () => _removeMissing(selected),
            icon: Icon(
              widget.section == WallSection.favorites
                  ? CupertinoIcons.heart_slash
                  : CupertinoIcons.trash,
              size: 16,
            ),
            label: Text(label),
          ),
        ],
      ),
    );
  }

  Widget _buildContent(BuildContext context) {
    final collection = _collection(widget.section);
    final visible = _filteredItems(collection);
    final selecting =
        _filter == _WallSubtitleFilter.missing &&
        widget.onRemoveMissing != null &&
        visible.isNotEmpty;
    final selected = selecting
        ? visible
              .where((item) => _selectedMissing.contains(item.watchKey))
              .toList()
        : const <MediaItemRecord>[];
    final library = widget.section == WallSection.library;
    final home = library && widget.showStart;
    final filtering =
        _searchController.text.isNotEmpty || _filter != _WallSubtitleFilter.all;
    final welcome =
        widget.items.isEmpty &&
        home &&
        widget.onPlayLocal != null &&
        !filtering;
    final tools =
        _showTools ||
        !Platform.isAndroid && widget.items.isEmpty && library && !welcome;
    // 用户主动排序、搜索或切到列表后，严格按筛选结果排列。
    final browsing =
        home &&
        !widget.listView &&
        _sortOrder == WallSortOrder.newestFirst &&
        _searchController.text.trim().isEmpty &&
        _filter == _WallSubtitleFilter.all;
    final recent = welcome || browsing
        ? _collection(WallSection.recent)
        : const <MediaItemRecord>[];
    final resume = recent
        .where(
          (item) => !item.missing && widget.history[item.watchKey]!.resumable,
        )
        .firstOrNull;
    // 续播条目从下面的网格移出。临时打开的文件永远不进入影视库队列。
    final featured = !browsing || welcome
        ? null
        : resume ?? (visible.length == 1 ? visible.first : null);
    final rest = featured == null
        ? visible
        : visible.where((item) => item.watchKey != featured.watchKey).toList();
    final queue = featured != null && rest.length < visible.length
        ? [featured, ...rest]
        : visible;
    return LayoutBuilder(
      builder: (context, box) {
        final mobile = Platform.isAndroid;
        final compact = mobile || box.maxWidth < 640;
        final compactHeight = mobile && box.maxHeight < 182;
        final margin = box.maxWidth < 515 ? 12.0 : kWallGridPadding;
        // 三张封面能排成完整一行时，不把最后一项单独挤到屏幕下方。
        final columns = mobile
            ? ((box.maxWidth - margin * 2 + 12) / 150).floor().clamp(1, 6)
            : wallColumnCount(box.maxWidth);
        final spacing = mobile ? 12.0 : kWallGridSpacing;
        final count = rest.length == 3 && columns == 2 && box.maxWidth >= 600
            ? 3
            : columns;
        final width =
            (box.maxWidth - 2 * margin - (count - 1) * spacing) / count;
        final history = widget.section != WallSection.library;
        final rows = widget.listView;
        // 手机卡片需容纳一行片名和两行观看记录。系统大字可能非线性缩放。
        final scaler = MediaQuery.textScalerOf(context);
        final extraHeight = mobile
            ? (scaler.scale(14) - 14).clamp(0.0, 30.0) * 1.6 +
                  (scaler.scale(11.5) - 11.5).clamp(0.0, 30.0) * 2.5 +
                  4
            : 0.0;
        final empty = visible.isEmpty && featured == null;
        final missing = collection.where((item) => item.missing).length;
        final separateFilters =
            defaultTargetPlatform == TargetPlatform.macOS &&
            (scaler.scale(13) > 15 ||
                (missing > 0 || _filter == _WallSubtitleFilter.missing) &&
                    box.maxWidth < 880);
        final inline =
            !welcome &&
            widget.onPlayLocal != null &&
            !compactHeight &&
            !separateFilters &&
            (mobile
                ? box.maxWidth >= 448
                : collection.length <= 6 &&
                      box.maxWidth >=
                          (widget.onOpenDrafts == null ? 590 : 660));
        final filters = collection.isNotEmpty || !library || filtering
            ? _filters(
                compact || inline && box.maxWidth < 960,
                inline ? 0 : margin,
                box.maxWidth,
                missing,
              )
            : null;
        Widget card(MediaItemRecord item, {bool focus = false}) {
          final watch = widget.history[item.watchKey] ?? const WatchEntry();
          final private = focus && (watch.direct || watch.directSource != null);
          return MediaLibraryCard(
            key: ValueKey(item.watchKey),
            focusNode: item.watchKey == _returnKey ? _returnFocus : null,
            item: item,
            selection: !selecting
                ? null
                : Checkbox(
                    key: ValueKey('wallSelect-${item.watchKey}'),
                    semanticLabel: '选择${item.title}',
                    value: _selectedMissing.contains(item.watchKey),
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    onChanged: _removing
                        ? null
                        : (value) {
                            _missingFocus.requestFocus();
                            setState(() {
                              if (value == true) {
                                _selectedMissing.add(item.watchKey);
                              } else {
                                _selectedMissing.remove(item.watchKey);
                              }
                            });
                          },
                  ),
            watch: watch,
            directThumbnails: history ? widget.directThumbnails : null,
            listView: rows,
            historyView: history,
            resumeView: widget.section == WallSection.resume,
            onRelocate: item.missing && widget.onRelocate != null
                ? () => widget.onRelocate!(item)
                : null,
            onRetry: item.missing && widget.onRetry != null
                ? () => widget.onRetry!(item)
                : null,
            onReadSubtitles:
                item.missing &&
                    widget.onReadSubtitles != null &&
                    _canReadOffline(item)
                ? () => widget.onReadSubtitles!(item)
                : null,
            featured: focus,
            privateTitle: private
                ? _ContinueTitle(
                    key: ValueKey(item.watchKey),
                    title: item.title,
                    direct: true,
                  )
                : null,
            onTap: () => _play(item, queue),
            onFavorite: widget.onFavorite == null
                ? null
                : () => widget.onFavorite!(item),
            onRestart: widget.onRestart == null
                ? null
                : () => _play(item, queue, restart: true),
            onDelete: widget.onDeleteMedia == null || watch.direct || history
                ? null
                : () => widget.onDeleteMedia!(item),
            onForget:
                widget.onForget != null &&
                    watch.playedAt > 0 &&
                    (history || private)
                ? () => widget.onForget!(item)
                : null,
            modelReady: widget.modelReady,
            onRecognize:
                widget.onRecognize != null &&
                    !item.missing &&
                    item.itemDirectory != null &&
                    // 内嵌轨要等播放才可知。核实没有库内字幕和缓存后仍可主动识别。
                    (item.awaitingRecognition ||
                        widget.captions[item.watchKey]?.source ==
                            SubtitleSource.unknown)
                ? () => widget.onRecognize!(item)
                : null,
          );
        }

        final showImport =
            !welcome && !(empty && library && !filtering && widget.showActions);
        final content = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (mobile && !compactHeight)
              _mobileToolbar(
                welcome: welcome,
                showTitle: !inline || filters == null || box.maxWidth >= 552,
                showImport: showImport,
                filters: inline ? filters : null,
              )
            else if (!mobile)
              _toolbar(
                welcome: welcome,
                showImport: showImport,
                filters: inline ? filters : null,
              ),
            ?widget.recoveryNotice,
            if (!inline && filters != null) filters,
            if (tools) _importTools(),
            if (selecting) _missingActions(visible, selected, margin),
            Expanded(
              child: welcome
                  ? PlayerOpenView(
                      onOpenLocal: widget.onPlayLocal,
                      onOpenStream: widget.onPlayStream,
                      openFileFocus: widget.openFileFocus,
                      openUrlFocus: widget.openUrlFocus,
                      onImport: widget.onImportMedia,
                      onOpenProject: widget.onOpenProject,
                      onModels: widget.onModels,
                      modelReady: widget.modelReady,
                      recent: recent.isEmpty
                          ? null
                          : _recentFiles(recent, resume),
                    )
                  : CustomScrollView(
                      key: PageStorageKey('wall-${widget.section.name}-$rows'),
                      controller: _scroll,
                      slivers: [
                        if (featured != null)
                          SliverPadding(
                            padding: EdgeInsets.fromLTRB(margin, 4, margin, 16),
                            sliver: SliverToBoxAdapter(
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    maxWidth: 960,
                                  ),
                                  child: card(featured, focus: true),
                                ),
                              ),
                            ),
                          ),
                        if (empty)
                          SliverFillRemaining(
                            hasScrollBody: false,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                vertical: 20,
                                horizontal: 12,
                              ),
                              child: collection.isNotEmpty || filtering
                                  ? _buildNoMatchState()
                                  : library
                                  ? _buildEmptyState()
                                  : _emptyCollection(),
                            ),
                          )
                        else if (rest.isNotEmpty)
                          SliverPadding(
                            padding: EdgeInsets.fromLTRB(margin, 4, margin, 12),
                            sliver: SliverGrid.builder(
                              gridDelegate:
                                  SliverGridDelegateWithFixedCrossAxisCount(
                                    crossAxisCount: rows ? 1 : count,
                                    mainAxisExtent:
                                        (rows ? 76 : width * 9 / 16 + 64) +
                                        extraHeight,
                                    crossAxisSpacing: spacing,
                                    mainAxisSpacing: rows ? 0 : 12,
                                  ),
                              itemCount: rest.length,
                              itemBuilder: (context, index) =>
                                  card(rest[index]),
                            ),
                          ),
                      ],
                    ),
            ),
            if (!welcome && !mobile && box.maxHeight >= 340)
              Padding(
                padding: EdgeInsets.symmetric(horizontal: margin, vertical: 8),
                child: Text(
                  '${library ? widget.libraryTitle : widget.section.label} · ${visible.length == collection.length ? visible.length : "${visible.length} / ${collection.length}"} 部影片',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11, color: StudioColors.textMuted),
                ),
              ),
          ],
        );
        return Focus(
          focusNode: _missingFocus,
          onKeyEvent: (_, event) {
            if (!selecting ||
                _removing ||
                event is! KeyDownEvent ||
                FocusManager.instance.primaryFocus?.context
                        ?.findAncestorWidgetOfExactType<EditableText>() !=
                    null) {
              return KeyEventResult.ignored;
            }
            final key = event.logicalKey;
            final keyboard = HardwareKeyboard.instance;
            if (key == LogicalKeyboardKey.keyA &&
                (keyboard.isMetaPressed || keyboard.isControlPressed)) {
              _selectAllMissing(visible, true);
            } else if (selected.isNotEmpty &&
                key == LogicalKeyboardKey.escape) {
              _selectAllMissing(visible, false);
            } else if (selected.isNotEmpty &&
                (key == LogicalKeyboardKey.delete ||
                    key == LogicalKeyboardKey.backspace)) {
              _removeMissing(selected);
            } else {
              return KeyEventResult.ignored;
            }
            return KeyEventResult.handled;
          },
          child: content,
        );
      },
    );
  }

  Widget _emptyCollection() => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          switch (widget.section) {
            WallSection.favorites => CupertinoIcons.heart,
            WallSection.resume => CupertinoIcons.play_rectangle,
            _ => CupertinoIcons.clock,
          },
          size: 38,
          color: StudioColors.textMuted,
        ),
        const SizedBox(height: 12),
        Text(
          switch (widget.section) {
            WallSection.favorites => '点击封面上的爱心，收藏喜欢的影片',
            WallSection.resume => '还没有未看完的影片',
            _ => '播放本地影片后，记录会出现在这里',
          },
          textAlign: TextAlign.center,
          style: TextStyle(color: StudioColors.textSecondary),
        ),
        if (widget.onSection != null)
          TextButton(
            onPressed: () => widget.onSection!(WallSection.library),
            child: Text(context.ui('浏览片库')),
          ),
      ],
    ),
  );

  Widget _recentFiles(List<MediaItemRecord> files, MediaItemRecord? resume) {
    final entries = files.take(4).toList(growable: false);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                context.ui('直接播放 · %1 条记录', <Object>[files.length]),
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: StudioColors.textPrimary,
                ),
              ),
            ),
            if (widget.onSection != null)
              TextButton(
                key: const Key('showAllRecent'),
                onPressed: () => widget.onSection!(WallSection.recent),
                child: const Text('查看全部'),
              ),
          ],
        ),
        for (final (index, file) in entries.indexed)
          _recentRow(file, entries, index, file.watchKey == resume?.watchKey),
      ],
    );
  }

  bool _canReadOffline(MediaItemRecord item) =>
      item.subtitleState != SubtitleState.none ||
      item.availability?.source == SubtitleSource.offlineCache ||
      widget.missingFiles[item.watchKey] == true;

  Widget _recentRow(
    MediaItemRecord item,
    List<MediaItemRecord> entries,
    int index,
    bool latest,
  ) {
    final watch = widget.history[item.watchKey]!;
    final action = item.missing
        ? '找回文件'
        : watch.resumable
        ? '继续播放'
        : '播放';
    final summary = item.missing
        ? '文件失效'
        : watchSummary(watch, item.mediaPath, compact: Platform.isMacOS);
    final subtitles =
        !item.missing &&
            item.availability != null &&
            item.availability!.source != SubtitleSource.none
        ? item.subtitleSummary(off: watch.subtitles.isOff)
        : null;
    return InkWell(
      key: ValueKey('recent-${item.watchKey}'),
      focusNode: item.watchKey == _returnKey ? _returnFocus : null,
      onTap: () => _play(item, entries),
      borderRadius: BorderRadius.circular(9),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 8),
        child: Row(
          children: [
            IconButton(
              key: latest ? const Key('continueLatest') : null,
              tooltip: action,
              icon: Icon(
                item.missing
                    ? CupertinoIcons.exclamationmark_circle
                    : CupertinoIcons.play_circle_fill,
                size: 29,
                semanticLabel: action,
                color: StudioColors.primary,
              ),
              onPressed: () => _play(item, entries),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _ContinueTitle(
                    title: item.title,
                    direct: watch.direct || watch.directSource != null,
                    index: index,
                  ),
                  Text(
                    Platform.isMacOS
                        ? '$summary\n${[watchDate(watch), ?subtitles].join(' · ')}'
                        : [
                            '${watchDate(watch)}  ·  $summary',
                            ?subtitles,
                          ].join('\n'),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      color: StudioColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  LinearProgressIndicator(
                    value: watch.progress,
                    minHeight: 3,
                    borderRadius: BorderRadius.circular(3),
                    color: StudioColors.primary,
                    backgroundColor: StudioColors.border,
                  ),
                ],
              ),
            ),
            if (widget.onFavorite != null ||
                widget.onForget != null ||
                (watch.resumable && widget.onRestart != null))
              PopupMenuButton<VoidCallback>(
                tooltip: '更多操作',
                icon: const Icon(
                  CupertinoIcons.ellipsis,
                  size: 16,
                  semanticLabel: '更多操作',
                ),
                onSelected: (action) => action(),
                itemBuilder: (_) => [
                  if (item.missing && widget.onRelocate != null)
                    PopupMenuItem(
                      value: () => widget.onRelocate!(item),
                      child: const Text('重新定位'),
                    ),
                  if (item.missing && widget.onRetry != null)
                    PopupMenuItem(
                      value: () => widget.onRetry!(item),
                      child: const Text('重试'),
                    ),
                  if (item.missing &&
                      widget.onReadSubtitles != null &&
                      _canReadOffline(item))
                    PopupMenuItem(
                      value: () => widget.onReadSubtitles!(item),
                      child: const Text('查看字幕'),
                    ),
                  if (!item.missing &&
                      watch.resumable &&
                      widget.onRestart != null)
                    PopupMenuItem(
                      value: () => _play(item, entries, restart: true),
                      child: const Text('从头播放'),
                    ),
                  if (widget.onFavorite != null)
                    PopupMenuItem(
                      value: () => widget.onFavorite!(item),
                      child: Text(watch.favorite ? '取消收藏' : '加入收藏'),
                    ),
                  if (widget.onForget != null)
                    PopupMenuItem(
                      value: () => widget.onForget!(item),
                      child: const Text('移除播放记录'),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  String get _layoutLabel {
    if (Platform.isAndroid) return widget.listView ? '封面视图' : '列表视图';
    final modifier = defaultTargetPlatform == TargetPlatform.macOS
        ? '⌘'
        : 'Ctrl+';
    return widget.listView ? '封面视图  ${modifier}1' : '列表视图  ${modifier}2';
  }

  Widget _filters(bool compact, double margin, double width, int missing) =>
      Padding(
        key: Platform.isAndroid ? _mobileFilters : null,
        padding: margin == 0
            ? EdgeInsets.zero
            : EdgeInsets.fromLTRB(margin, 0, margin - 4, 10),
        child: Row(
          children: [
            Expanded(
              child: Semantics(
                label: '搜索片名或文件名',
                child: TextField(
                  key: const Key('wallSearchField'),
                  controller: _searchController,
                  focusNode: widget.searchFocus,
                  selectAllOnFocus: true,
                  onChanged: (_) => _changeFilters(() {}),
                  style: const TextStyle(fontSize: 13),
                  decoration: InputDecoration(
                    hint: ExcludeSemantics(
                      child: Text(
                        width < 445 || margin == 0 && width < 900
                            ? '搜索'
                            : '搜索片名或文件名',
                      ),
                    ),
                    prefixIconConstraints: const BoxConstraints(minWidth: 36),
                    prefixIcon: const Icon(
                      CupertinoIcons.search,
                      size: 16,
                    ),
                    suffixIcon: _searchController.text.isEmpty
                        ? !Platform.isAndroid && width > 490 && (margin > 0 || width >= 780)
                              ? Center(
                                  widthFactor: 1,
                                  child: Text(
                                    defaultTargetPlatform == TargetPlatform.macOS
                                        ? '⌘F'
                                        : 'Ctrl+F',
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: StudioColors.textMuted,
                                    ),
                                  ),
                                )
                              : null
                        : IconButton(
                            tooltip: '清除搜索',
                            icon: const Icon(
                              Icons.cancel_outlined,
                              size: 15,
                              semanticLabel: '清除搜索',
                            ),
                            onPressed: () =>
                                _changeFilters(_searchController.clear),
                          ),
                    filled: true,
                    fillColor: StudioColors.surfaceSubtle,
                    isDense: true,
                    constraints: BoxConstraints(maxHeight: Platform.isAndroid ? 44 : 36),
                    contentPadding: const EdgeInsets.symmetric(vertical: 9),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            if (width >= (Platform.isAndroid ? 900 : 475) &&
                (missing > 0 || _filter == _WallSubtitleFilter.missing))
              Tooltip(
                message: _filter == _WallSubtitleFilter.missing
                    ? '显示全部影片'
                    : '仅显示失效文件',
                child: TextButton.icon(
                  key: const Key('wallMissingOnly'),
                  icon: const Icon(
                    CupertinoIcons.exclamationmark_circle,
                    size: 15,
                  ),
                  label: Text('失效 $missing'),
                  style: TextButton.styleFrom(
                    foregroundColor: _filter == _WallSubtitleFilter.missing
                        ? StudioColors.primaryBright
                        : StudioColors.textSecondary,
                    backgroundColor: _filter == _WallSubtitleFilter.missing
                        ? StudioColors.primary.withValues(alpha: .12)
                        : null,
                    textStyle: const TextStyle(fontSize: 12),
                    minimumSize: const Size(0, 32),
                  ),
                  onPressed: () => _changeFilters(() {
                    _filter = _filter == _WallSubtitleFilter.missing
                        ? _WallSubtitleFilter.all
                        : _WallSubtitleFilter.missing;
                  }),
                ),
              ),
            PopupMenuButton<_WallSubtitleFilter>(
              tooltip: '筛选字幕',
              initialValue: _filter,
              onSelected: (f) => _changeFilters(() => _filter = f),
              itemBuilder: (_) => [
                for (final f in _WallSubtitleFilter.values)
                  if (f != _WallSubtitleFilter.missing ||
                      missing > 0 ||
                      f == _filter)
                    CheckedPopupMenuItem(
                      value: f,
                      checked: _filter == f,
                      child: Text(f.label),
                    ),
              ],
              child: _tool(
                Icons.filter_list_rounded,
                '筛选',
                _filter == _WallSubtitleFilter.all ? '字幕' : _filter.label,
                compact,
              ),
            ),
            if (widget.section == WallSection.library ||
                widget.section == WallSection.favorites)
              PopupMenuButton<WallSortOrder>(
                key: const Key('wallSortButton'),
                tooltip: '排序方式',
                initialValue: _sortOrder,
                onSelected: (order) => _changeFilters(() => _sortOrder = order),
                itemBuilder: (_) => [
                  for (final order in WallSortOrder.values)
                    PopupMenuItem(
                      value: order,
                      child: Semantics(
                        selected: _sortOrder == order,
                        child: Text(order.label),
                      ),
                    ),
                ],
                child: _tool(
                  CupertinoIcons.arrow_up_arrow_down,
                  '排序方式',
                  _sortOrder.label,
                  compact,
                ),
              ),
            if (widget.onLayout != null)
              IconButton(
                tooltip: _layoutLabel,
                onPressed: widget.onLayout,
                icon: Icon(
                  widget.listView
                      ? Icons.grid_view_rounded
                      : Icons.view_list_rounded,
                  semanticLabel: _layoutLabel,
                  size: 19,
                ),
              ),
            if (!Platform.isAndroid && width <= 310) _toolsButton(_showTools),
          ],
        ),
      );

  Widget _importTools() => Padding(
    key: const Key('wallImportTools'),
    padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
    child: Row(
      children: [
        Icon(CupertinoIcons.link, size: 15, color: StudioColors.warmTextFaint),
        const SizedBox(width: 8),
        Expanded(
          child: TextField(
            controller: _linkController,
            onSubmitted: _handleLinkSubmit,
            style: TextStyle(fontSize: 13, color: StudioColors.textPrimary),
            decoration: InputDecoration(
              hintText: Platform.isAndroid
                  ? '粘贴视频链接'
                  : '$_pasteShortcut粘贴视频链接下载，或把本地视频拖进来',
              hintStyle: TextStyle(
                fontSize: 12,
                color: StudioColors.warmTextPlaceholder,
              ),
              border: InputBorder.none,
              isDense: true,
              contentPadding: EdgeInsets.zero,
            ),
          ),
        ),
        if (widget.extraActions != null)
          Flexible(
            flex: 3,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: widget.extraActions!,
              ),
            ),
          ),
        const SizedBox(width: 6),
      ],
    ),
  );

  Widget _tool(IconData icon, String action, String label, bool compact) =>
      Semantics(
        button: true,
        label: '$action，$label',
        excludeSemantics: true,
        child: Padding(
          padding: Platform.isAndroid
              ? const EdgeInsets.all(12)
              : const EdgeInsets.symmetric(horizontal: 9, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: Platform.isAndroid ? 19 : 16,
                color: StudioColors.textSecondary,
              ),
              if (!compact) ...[
                const SizedBox(width: 5),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 12,
                    color: StudioColors.textSecondary,
                  ),
                ),
              ],
            ],
          ),
        ),
      );
  Widget _buildNoMatchState() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(
            CupertinoIcons.line_horizontal_3_decrease_circle,
            size: 36,
            color: StudioColors.textMuted,
          ),
          const SizedBox(height: 10),
          Text(
            _searchController.text.trim().isNotEmpty
                ? '未找到“${_searchController.text.trim()}”'
                : _filter == _WallSubtitleFilter.missing
                ? '没有失效文件'
                : '没有符合当前筛选条件的影片',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13, color: StudioColors.textSecondary),
          ),
          const SizedBox(height: 10),
          TextButton(
            onPressed: () {
              _searchController.clear();
              _changeFilters(() => _filter = _WallSubtitleFilter.all);
              widget.searchFocus?.requestFocus();
            },
            child: const Text('清除筛选'),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: StudioColors.surfaceElevated,
              shape: BoxShape.circle,
              border: Border.all(color: StudioColors.border, width: 1),
            ),
            child: Icon(
              CupertinoIcons.film,
              size: 40,
              color: StudioColors.textMuted,
            ),
          ),
          const SizedBox(height: 16),
          Text(
            Platform.isAndroid ? '从设备中选择影片' : '把本地视频拖到这里导入，或在上方输入框粘贴链接下载',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: StudioColors.textSecondary,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '选一个音频或视频文件开始',
            style: TextStyle(fontSize: 12, color: StudioColors.textMuted),
          ),
          if (widget.showActions) ...<Widget>[
            const SizedBox(height: 20),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: <Widget>[
                FilledButton.icon(
                  key: const Key('pickAudioFile'),
                  onPressed: widget.onImportMedia,
                  icon: const Icon(CupertinoIcons.arrow_up_doc, size: 16),
                  label: Text(context.ui('加入影视库')),
                ),
                OutlinedButton.icon(
                  onPressed: widget.onOpenProject,
                  icon: const Icon(CupertinoIcons.folder_open, size: 16),
                  label: Text(context.ui('打开剪辑工程')),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// 直接播放的历史跨片库共享。仅在首页收起文件名，离开续播卡后也收起。
class _ContinueTitle extends StatefulWidget {
  const _ContinueTitle({
    super.key,
    required this.title,
    required this.direct,
    this.index,
  });

  final int? index;

  final String title;
  final bool direct;

  @override
  State<_ContinueTitle> createState() => _ContinueTitleState();
}

class _ContinueTitleState extends State<_ContinueTitle> {
  bool _revealed = false;

  @override
  Widget build(BuildContext context) {
    final title = Text(
      widget.direct && !_revealed
          ? (widget.index ?? 0) == 0
                ? '上次播放的文件'
                : '本地文件 · ${widget.index! + 1}'
          : widget.title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        color: StudioColors.textPrimary,
        fontSize: widget.index == null ? 17 : 13,
        fontWeight: FontWeight.w600,
      ),
    );
    if (!widget.direct) return title;
    final toggleLabel = _revealed ? '隐藏文件名' : '显示文件名';
    return Row(
      children: [
        Expanded(child: title),
        const SizedBox(width: 6),
        IconButton(
          tooltip: toggleLabel,
          icon: Icon(
            _revealed ? CupertinoIcons.eye_slash : CupertinoIcons.eye,
            semanticLabel: toggleLabel,
          ),
          iconSize: 16,
          color: StudioColors.textSecondary,
          style: IconButton.styleFrom(
            minimumSize: const Size.square(28),
            padding: EdgeInsets.zero,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          onPressed: () => setState(() => _revealed = !_revealed),
        ),
      ],
    );
  }
}
