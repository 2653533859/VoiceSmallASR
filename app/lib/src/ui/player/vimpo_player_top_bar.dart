/// 播放器顶部 Apple Glass 工具栏：返回、标题、模式胶囊与功能入口。
library;

import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:vsasr_app/src/settings/ui_strings.dart';
import 'package:vsasr_app/src/ui/theme/studio_theme.dart';

enum VimpoPlayerMode { cinema, studio }

class VimpoPlayerTopBar extends StatelessWidget {
  const VimpoPlayerTopBar({
    super.key,
    required this.videoTitle,
    this.titleAction,
    this.onMenuVisibilityChanged,
    required this.mode,
    required this.onModeChanged,
    required this.sidebarOpen,
    required this.onToggleSidebar,
    required this.totalSeconds,
    required this.segmentCount,
    required this.sourceLanguage,
    required this.targetLanguage,
    this.onBack,
    this.fullscreen = false,
    this.onOpenLocalFile,
    this.onTranscribe,
    this.transcribing = false,
    this.modelReady = true,
    this.modelProgressLabel,
    this.recognitionFailed = false,
    this.onShowProgress,
    this.progress,
    this.onOpenPlaylist,
    this.onJump,
    this.onHideControls,
    this.onPin,
    this.onPinPlaying,
    this.pinPlaying = false,
    this.pinned = false,
    this.onPicture,
    this.pictureLabel = '进入画中画',
    this.pictureActive = false,
    this.favorite = false,
    this.onFavorite,
    this.onOpenNetworkStream,
    this.onImportSubtitle,
    this.onEncodeHardSubtitles,
    this.onExport,
    this.onSaveProject,
    this.recentProjects = const <String>[],
    this.onOpenRecentProject,
    this.onDiagnostics,
    this.historyAvailable = false,
    this.onHistory,
    this.showMultiTrackEditor = false,
    this.onOpenMultiTrackEditor,
    this.onSettings,
    this.onShowInfo,
  });

  final String videoTitle;
  final Widget? titleAction;
  final VimpoPlayerMode mode;
  final ValueChanged<VimpoPlayerMode> onModeChanged;
  final bool sidebarOpen;
  final VoidCallback onToggleSidebar;
  final double totalSeconds;
  final int segmentCount;
  final String sourceLanguage;
  final String targetLanguage;
  final VoidCallback? onBack;
  final bool fullscreen;
  final VoidCallback? onOpenLocalFile;
  final VoidCallback? onTranscribe;
  final bool transcribing;
  final bool modelReady;
  final String? modelProgressLabel;
  final bool recognitionFailed;
  final VoidCallback? onShowProgress;
  final double? progress;
  final VoidCallback? onOpenPlaylist;
  final VoidCallback? onJump;
  final VoidCallback? onHideControls;
  final VoidCallback? onPin;
  final VoidCallback? onPinPlaying;
  final bool pinPlaying;
  final bool pinned;
  final VoidCallback? onPicture;
  final String pictureLabel;
  final bool pictureActive;
  final bool favorite;
  final VoidCallback? onFavorite;
  final VoidCallback? onOpenNetworkStream;
  final VoidCallback? onImportSubtitle;
  final VoidCallback? onEncodeHardSubtitles;
  final VoidCallback? onExport;
  final VoidCallback? onSaveProject;
  final List<String> recentProjects;
  final ValueChanged<String>? onOpenRecentProject;
  final VoidCallback? onDiagnostics;
  final bool historyAvailable;
  final VoidCallback? onHistory;
  final bool showMultiTrackEditor;
  final VoidCallback? onOpenMultiTrackEditor;
  final VoidCallback? onSettings;
  final VoidCallback? onShowInfo;
  final ValueChanged<bool>? onMenuVisibilityChanged;

  bool get cinema => mode == VimpoPlayerMode.cinema;
  bool get _reading => cinema && sidebarOpen;
  bool get _touch => Platform.isAndroid && cinema;
  double get _studioWidth => _touch ? 540 : 245;
  double get _favoriteWidth => _touch ? 370 : 360;
  bool _showPicture(double width) =>
      width >= 460 && (!_reading || pictureActive);
  bool _showPin(double width) =>
      width >= 540 && (!_reading || pinned || pinPlaying);
  Color get ink => cinema ? Colors.white : StudioColors.textPrimary;

  @override
  Widget build(BuildContext context) {
    final mac = defaultTargetPlatform == TargetPlatform.macOS && !fullscreen;
    return DecoratedBox(
      decoration: cinema
          ? const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0x99000000), Colors.transparent],
              ),
            )
          : BoxDecoration(
              color: StudioColors.chromePanel,
              border: Border(
                bottom: BorderSide(color: StudioColors.glassBorder),
              ),
            ),
      child: Material(
        type: MaterialType.transparency,
        child: LayoutBuilder(
          builder: (context, box) {
            final available = box.maxWidth - (mac ? 74 : 0);
            final compact = available < 540;
            return Padding(
              padding: _touch
                  ? const EdgeInsets.fromLTRB(4, 2, 4, 8)
                  : EdgeInsets.fromLTRB(mac ? 78 : 8, 4, 8, cinema ? 14 : 4),
              child: SizedBox(
                height: _touch ? 48 : 36,
                child: Row(
                  children: [
                    if (onBack != null)
                      _button(
                        CupertinoIcons.back,
                        '返回影视库',
                        onBack!,
                        key: 'playerBackButton',
                      ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: titleAction == null
                          ? Text(
                              videoTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: ink,
                                fontSize: _touch ? 15 : 13,
                                fontWeight: FontWeight.w600,
                              ),
                            )
                          : Align(
                              alignment: Alignment.centerLeft,
                              child: titleAction,
                            ),
                    ),
                    if (onFavorite != null && available >= _favoriteWidth)
                      _button(
                        favorite
                            ? CupertinoIcons.heart_fill
                            : CupertinoIcons.heart,
                        favorite ? '取消收藏' : '加入收藏',
                        onFavorite!,
                        key: 'playerFavorite',
                        color: favorite ? const Color(0xFFFF6961) : ink,
                      ),
                    if (_touch &&
                        available >= 245 &&
                        available < 480 &&
                        (onTranscribe != null || transcribing))
                      _button(
                        CupertinoIcons.waveform,
                        transcribing ? '查看识别进度' : '识别字幕',
                        transcribing
                            ? onShowProgress ?? onToggleSidebar
                            : onTranscribe!,
                        key: 'stageGenerateSubtitles',
                        color: transcribing ? StudioColors.primaryBright : ink,
                      )
                    else if (!_touch &&
                        cinema &&
                        transcribing &&
                        available >= 220 &&
                        available < 380)
                      _button(
                        CupertinoIcons.waveform,
                        progress == null
                            ? '查看识别进度'
                            : '识别中 ${(progress! * 100).round()}%',
                        onShowProgress ?? onToggleSidebar,
                        key: 'stageGenerateSubtitles',
                        color: StudioColors.primaryBright,
                      )
                    else if (cinema &&
                        (onTranscribe != null || transcribing) &&
                        available >= (_touch ? 480 : 380))
                      Tooltip(
                        message: transcribing
                            ? '查看识别进度'
                            : modelProgressLabel != null
                            ? modelProgressLabel!
                            : !modelReady
                            ? '选择语言并准备本机模型'
                            : recognitionFailed
                            ? '重试本地识别'
                            : '边播边生成字幕',
                        child: TextButton.icon(
                          key: const Key('stageGenerateSubtitles'),
                          style: _textStyle,
                          icon: Icon(
                            !modelReady && !transcribing
                                ? CupertinoIcons.arrow_down_circle
                                : recognitionFailed
                                ? CupertinoIcons.arrow_clockwise
                                : CupertinoIcons.waveform,
                            size: 16,
                          ),
                          label: Text(
                            transcribing
                                ? progress == null
                                      ? '识别中'
                                      : '识别中 ${(progress! * 100).round()}%'
                                : modelProgressLabel != null
                                ? '准备模型'
                                : recognitionFailed
                                ? '重试识别'
                                : '识别字幕',
                          ),
                          onPressed: transcribing
                              ? onShowProgress ?? onToggleSidebar
                              : onTranscribe,
                        ),
                      ),
                    if (!_touch &&
                        _reading &&
                        available >= 245 &&
                        available < 460)
                      _button(
                        CupertinoIcons.scissors,
                        '工作室',
                        () => onModeChanged(VimpoPlayerMode.studio),
                        key: 'playerModeSwitch',
                      )
                    else if (available >= _studioWidth)
                      TextButton.icon(
                        key: const Key('playerModeSwitch'),
                        style: _textStyle,
                        icon: Icon(
                          cinema
                              ? CupertinoIcons.scissors
                              : CupertinoIcons.film,
                          size: 15,
                        ),
                        label: Text(cinema ? '工作室' : '影院'),
                        onPressed: () => onModeChanged(
                          cinema
                              ? VimpoPlayerMode.studio
                              : VimpoPlayerMode.cinema,
                        ),
                      ),
                    if (showMultiTrackEditor &&
                        onOpenMultiTrackEditor != null &&
                        available >= 330)
                      _button(
                        CupertinoIcons.slider_horizontal_3,
                        '多轨剪辑',
                        onOpenMultiTrackEditor!,
                        key: 'playerOpenEditor',
                      ),
                    if (!cinema && onExport != null && !compact)
                      _button(
                        CupertinoIcons.arrow_down_circle,
                        '导出字幕',
                        onExport!,
                        key: 'playerExportButton',
                      ),
                    if (!cinema && onSettings != null && !compact)
                      _button(CupertinoIcons.gear_alt, '设置', onSettings!),
                    if (cinema && onPicture != null && _showPicture(available))
                      _button(
                        pictureActive
                            ? CupertinoIcons.rectangle_fill_on_rectangle_fill
                            : CupertinoIcons.rectangle_on_rectangle,
                        '$pictureLabel (⇧⌘P)',
                        onPicture!,
                        key: 'cinemaPicture',
                        color: pictureActive ? StudioColors.primaryBright : ink,
                      ),
                    if (cinema && onPin != null && _showPin(available))
                      _button(
                        pinned || pinPlaying
                            ? CupertinoIcons.pin_fill
                            : CupertinoIcons.pin,
                        pinned ? '取消置顶 (⇧⌘T)' : '窗口置顶 (⇧⌘T)',
                        onPin!,
                        key: 'cinemaPin',
                        color: pinned || pinPlaying
                            ? StudioColors.primaryBright
                            : ink,
                      ),
                    _more(context, available),
                    if (available >= 146 && !_reading)
                      _button(
                        _touch
                            ? CupertinoIcons.text_alignleft
                            : CupertinoIcons.sidebar_right,
                        _touch
                            ? '字幕文稿'
                            : sidebarOpen
                            ? '收起侧栏'
                            : '展开侧栏',
                        onToggleSidebar,
                        key: 'playerSidebar',
                        color: sidebarOpen && !cinema
                            ? StudioColors.primary
                            : ink,
                      ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  ButtonStyle get _textStyle => TextButton.styleFrom(
    foregroundColor: ink,
    textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
    padding: const EdgeInsets.symmetric(horizontal: 9),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
  );

  Widget _button(
    IconData icon,
    String tooltip,
    VoidCallback action, {
    String? key,
    Color? color,
  }) => SizedBox.square(
    dimension: _touch ? 46 : 34,
    child: IconButton(
      key: key == null ? null : Key(key),
      tooltip: tooltip,
      padding: EdgeInsets.zero,
      style: IconButton.styleFrom(
        hoverColor: ink.withValues(alpha: .12),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
      ),
      icon: Icon(
        icon,
        size: _touch ? 21 : 17,
        color: color ?? ink,
        semanticLabel: tooltip,
      ),
      onPressed: action,
    ),
  );

  void _gestureGuide(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(context.ui('播放手势')),
        scrollable: true,
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final line in [
              '轻触画面显示或隐藏控件',
              '双击中间播放或暂停',
              '双击左侧或右侧后退或前进 10 秒',
              '左右滑动预览时间，松手定位',
              '上下滑动调节播放器音量',
              '拖动进度条时向上移，可精细定位',
            ])
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Text(context.ui(line)),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: Text(context.ui('关闭')),
          ),
        ],
      ),
    );
  }

  Widget _more(BuildContext context, double available) {
    PopupMenuEntry<VoidCallback> item(
      String title,
      IconData icon,
      VoidCallback action, {
      String? key,
      String? shortcut,
    }) => PopupMenuItem(
      key: key == null ? null : Key(key),
      height: Platform.isAndroid ? 48 : 34,
      value: action,
      child: Row(
        children: [
          Icon(icon, size: 15),
          const SizedBox(width: 10),
          Expanded(child: Text(title, style: const TextStyle(fontSize: 13))),
          if (!Platform.isAndroid && shortcut != null)
            Text(
              shortcut,
              style: TextStyle(fontSize: 12, color: StudioColors.textMuted),
            ),
        ],
      ),
    );
    return PopupMenuButton<VoidCallback>(
      key: const Key('playerMoreMenu'),
      tooltip: '更多操作',
      constraints: const BoxConstraints.tightFor(width: 214),
      padding: EdgeInsets.zero,
      child: SizedBox.square(
        dimension: _touch ? 46 : 34,
        child: Icon(
          CupertinoIcons.ellipsis_circle,
          size: _touch ? 22 : 18,
          color: ink,
          semanticLabel: '更多操作',
        ),
      ),
      onOpened: () => onMenuVisibilityChanged?.call(true),
      onCanceled: () => onMenuVisibilityChanged?.call(false),
      onSelected: (action) {
        onMenuVisibilityChanged?.call(false);
        action();
      },
      itemBuilder: (_) => [
        if (_touch)
          item(
            context.ui('播放手势'),
            Icons.touch_app_outlined,
            () => _gestureGuide(context),
            key: 'playerGestureGuide',
          ),
        if (onOpenLocalFile != null)
          item(
            '打开文件…',
            CupertinoIcons.folder,
            onOpenLocalFile!,
            shortcut: '⌘O',
          ),
        if (onOpenNetworkStream != null)
          item(
            '打开网址…',
            CupertinoIcons.globe,
            onOpenNetworkStream!,
            key: 'videoOpenStream',
            shortcut: '⇧⌘O',
          ),
        if (onOpenPlaylist != null)
          item(
            '播放列表',
            CupertinoIcons.list_bullet,
            onOpenPlaylist!,
            shortcut: 'P',
          ),
        if (onJump != null)
          item('跳转至…', CupertinoIcons.time, onJump!, shortcut: '⌘J'),
        if (!_touch && onHideControls != null)
          item(
            '临时隐藏控制栏',
            CupertinoIcons.eye_slash,
            onHideControls!,
            shortcut: 'H',
          ),
        if (onPicture != null && !_showPicture(available))
          item(
            pictureLabel,
            CupertinoIcons.rectangle_on_rectangle,
            onPicture!,
            key: 'cinemaPicture',
            shortcut: '⇧⌘P',
          ),
        if (onPin != null && !_showPin(available))
          item(
            pinned ? '取消置顶' : '窗口置顶',
            CupertinoIcons.pin,
            onPin!,
            shortcut: '⇧⌘T',
          ),
        if (onPinPlaying != null)
          item(
            pinPlaying ? '关闭仅播放时置顶' : '仅播放时置顶',
            pinPlaying ? CupertinoIcons.checkmark : CupertinoIcons.pin,
            onPinPlaying!,
            key: 'cinemaPinPlaying',
          ),
        if (available < _studioWidth)
          item(
            cinema ? '工作室' : '影院',
            CupertinoIcons.film,
            () => onModeChanged(
              cinema ? VimpoPlayerMode.studio : VimpoPlayerMode.cinema,
            ),
          ),
        if (available < _favoriteWidth && onFavorite != null)
          item(favorite ? '取消收藏' : '加入收藏', CupertinoIcons.heart, onFavorite!),
        if (available < 330 &&
            showMultiTrackEditor &&
            onOpenMultiTrackEditor != null)
          item('多轨剪辑', CupertinoIcons.scissors, onOpenMultiTrackEditor!),
        if (onOpenLocalFile != null ||
            onOpenNetworkStream != null ||
            onJump != null)
          const PopupMenuDivider(),
        if (transcribing && onShowProgress != null)
          item('查看识别进度', CupertinoIcons.waveform, onShowProgress!)
        else if (onTranscribe != null)
          item(
            modelProgressLabel != null
                ? '查看模型进度'
                : recognitionFailed ? '重试识别' : '识别字幕',
            CupertinoIcons.waveform,
            onTranscribe!,
          ),
        if (onImportSubtitle != null)
          item('导入字幕', CupertinoIcons.captions_bubble, onImportSubtitle!),
        if (onExport != null && (cinema || available < 540))
          item(
            '导出字幕',
            CupertinoIcons.arrow_down_circle,
            onExport!,
            key: 'playerExportButton',
          ),
        if (onEncodeHardSubtitles != null)
          item('压制硬字幕', CupertinoIcons.wand_stars, onEncodeHardSubtitles!),
        if (onSaveProject != null)
          item('保存项目', CupertinoIcons.tray_arrow_down, onSaveProject!),
        if (onShowInfo != null)
          item('影片信息', CupertinoIcons.info_circle, onShowInfo!),
        if (onSettings != null && (cinema || available < 540))
          item('设置与模型…', CupertinoIcons.gear_alt, onSettings!, shortcut: '⌘,'),
      ],
    );
  }
}
