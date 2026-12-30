import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:vsasr_app/src/settings/ui_strings.dart';
import 'package:vsasr_app/src/ui/theme/studio_theme.dart';

/// 播放入口与入库操作分开。宽窗下最近播放和打开操作并排，窄窗共用滚动区域。
class PlayerOpenView extends StatelessWidget {
  const PlayerOpenView({
    super.key,
    this.onOpenLocal,
    this.onOpenStream,
    this.openFileFocus,
    this.openUrlFocus,
    this.onLibrary,
    this.onImport,
    this.onOpenProject,
    this.onModels,
    this.modelReady = true,
    this.cinema = false,
    this.recent,
    this.title,
    this.footer,
  });

  final VoidCallback? onOpenLocal;
  final VoidCallback? onOpenStream;
  final FocusNode? openFileFocus;
  final FocusNode? openUrlFocus;
  final VoidCallback? onLibrary;
  final VoidCallback? onImport;
  final VoidCallback? onOpenProject;
  final VoidCallback? onModels;
  final bool modelReady;
  final bool cinema;
  final Widget? recent;
  final String? title;
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    final mac = defaultTargetPlatform == TargetPlatform.macOS;
    final ink = cinema ? Colors.white : StudioColors.textPrimary;
    final muted = cinema ? Colors.white60 : StudioColors.textSecondary;
    final accent = cinema ? Colors.white : StudioColors.primaryBright;
    Widget action(
      IconData icon,
      String label,
      String detail,
      String id,
      VoidCallback tap, {
      FocusNode? focus,
      bool autofocus = false,
    }) => Semantics(
      button: true,
      hint: Platform.isAndroid || detail.isEmpty ? null : detail,
      child: InkWell(
        key: Key(id),
        focusNode: focus,
        autofocus: autofocus,
        focusColor: accent.withValues(alpha: .16),
        onTap: tap,
        hoverColor: accent.withValues(alpha: .09),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: 15,
            vertical: Platform.isAndroid ? 17 : 13,
          ),
          child: Row(
            children: [
              Icon(icon, color: accent, size: 19),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                    color: ink,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              if (Platform.isAndroid)
                Icon(CupertinoIcons.chevron_right, color: muted, size: 15)
              else
                ExcludeSemantics(
                  child: Text(
                    detail,
                    style: TextStyle(fontSize: 12, color: muted),
                  ),
                ),
            ],
          ),
        ),
      ),
    );

    return Material(
      color: cinema ? const Color(0xFF1B1C1F) : Colors.transparent,
      child: LayoutBuilder(
        builder: (context, box) {
          final split =
              recent != null &&
              (box.maxWidth >= 590 ||
                  box.maxWidth >= 500 && box.maxHeight < 420);
          final short = box.maxHeight < 400 || (recent != null && !split);
          final start = SizedBox(
            width: 326,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!short)
                  Image.asset(
                    'macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_256.png',
                    width: 86,
                    height: 86,
                    excludeFromSemantics: true,
                  ),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    title ?? (cinema ? context.ui('准备播放') : 'VoiceSmallASR'),
                    style: TextStyle(
                      color: ink,
                      fontWeight: FontWeight.w600,
                      fontSize: short ? 21 : 25,
                      letterSpacing: -.5,
                    ),
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  context.ui('直接播放，无需导入或下载模型'),
                  style: TextStyle(color: muted, fontSize: 12),
                  textAlign: TextAlign.center,
                ),
                SizedBox(height: short ? 14 : 22),
                Material(
                  color: cinema
                      ? Colors.white.withValues(alpha: .07)
                      : StudioColors.surfaceSubtle,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: BorderSide(color: ink.withValues(alpha: .09)),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    children: [
                      if (onOpenLocal != null)
                        action(
                          CupertinoIcons.folder_open,
                          context.ui('打开文件播放'),
                          mac ? '⌘O' : 'Ctrl+O',
                          'playerQuickOpenLocal',
                          onOpenLocal!,
                          focus: openFileFocus,
                          autofocus: title != null,
                        ),
                      if (onOpenStream != null) ...[
                        Divider(
                          height: 1,
                          indent: 46,
                          color: ink.withValues(alpha: .09),
                        ),
                        action(
                          CupertinoIcons.globe,
                          context.ui('打开网址'),
                          mac ? '⇧⌘O' : 'Ctrl+Shift+O',
                          'playerQuickOpenStream',
                          onOpenStream!,
                          focus: openUrlFocus,
                        ),
                      ],
                      if (onLibrary != null)
                        action(
                          CupertinoIcons.film,
                          context.ui('浏览片库'),
                          '',
                          'playerQuickOpenLibrary',
                          onLibrary!,
                        ),
                    ],
                  ),
                ),
                if (onImport != null || onOpenProject != null) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 6,
                    children: [
                      if (onImport != null)
                        Tooltip(
                          message: context.ui('加入影视库，集中管理影片、字幕和片段'),
                          key: const Key('pickAudioFile'),
                          child: TextButton.icon(
                            key: const Key('playerQuickImport'),
                            onPressed: onImport,
                            icon: const Icon(
                              CupertinoIcons.tray_arrow_down,
                              size: 15,
                            ),
                            label: Text(context.ui('加入影视库')),
                          ),
                        ),
                      if (onOpenProject != null)
                        TextButton.icon(
                          key: const Key('playerOpenProject'),
                          onPressed: onOpenProject,
                          icon: const Icon(CupertinoIcons.doc, size: 15),
                          label: Text(context.ui('打开剪辑工程')),
                        ),
                    ],
                  ),
                ],
                if (onModels != null)
                  TextButton.icon(
                    key: const Key('playerModelSettings'),
                    onPressed: onModels,
                    icon: Icon(CupertinoIcons.waveform, size: 14, color: muted),
                    label: Text(
                      modelReady
                          ? context.ui('本地 AI 字幕已就绪')
                          : context.ui('设置本地 AI 字幕'),
                      style: TextStyle(fontSize: 12, color: muted),
                    ),
                  ),
                if (footer != null) ...[const SizedBox(height: 10), footer!],
                if (Platform.isMacOS && !cinema) ...[
                  const SizedBox(height: 4),
                  Text(
                    context.ui('直接打开影片也会在本机缓存识别字幕'),
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 12, color: muted),
                  ),
                ],
              ],
            ),
          );
          return Center(
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(16, cinema ? 54 : 8, 16, 20),
              child: recent == null
                  ? start
                  : split
                  ? ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 800),
                      child: Row(
                        children: [
                          Flexible(child: Center(child: start)),
                          SizedBox(width: box.maxWidth < 690 ? 14 : 28),
                          Expanded(child: recent!),
                        ],
                      ),
                    )
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        start,
                        const SizedBox(height: 16),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 398),
                          child: recent!,
                        ),
                      ],
                    ),
            ),
          );
        },
      ),
    );
  }
}
