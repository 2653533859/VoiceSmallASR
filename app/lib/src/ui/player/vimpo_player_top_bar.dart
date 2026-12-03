/// 播放器顶部 Apple Glass 工具栏：返回、标题、模式胶囊与功能入口。
library;

import 'package:flutter/material.dart';
import 'package:vsasr_app/src/ui/theme/apple_glass.dart';
import 'package:vsasr_app/src/ui/theme/studio_theme.dart';

enum VimpoPlayerMode { cinema, studio }

class VimpoPlayerTopBar extends StatelessWidget {
  const VimpoPlayerTopBar({
    super.key,
    required this.videoTitle,
    required this.mode,
    required this.onModeChanged,
    required this.sidebarOpen,
    required this.onToggleSidebar,
    required this.totalSeconds,
    required this.segmentCount,
    required this.sourceLanguage,
    required this.targetLanguage,
    this.onBack,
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
  final VimpoPlayerMode mode;
  final ValueChanged<VimpoPlayerMode> onModeChanged;
  final bool sidebarOpen;
  final VoidCallback onToggleSidebar;
  final double totalSeconds;
  final int segmentCount;
  final String sourceLanguage;
  final String targetLanguage;
  final VoidCallback? onBack;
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

  @override
  Widget build(BuildContext context) {
    return AppleGlassSurface(
      borderRadius: BorderRadius.zero,
      blurSigma: 22,
      border: Border(
        bottom: BorderSide(color: StudioColors.glassBorder, width: 0.8),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: SizedBox(
        height: 48,
        child: Row(
          children: <Widget>[
            if (onBack != null)
              IconButton(
                key: const Key('playerBackButton'),
                tooltip: '返回影视库',
                icon: Icon(
                  Icons.arrow_back_ios_new_rounded,
                  size: 14,
                  color: StudioColors.warmTextTertiary,
                ),
                onPressed: onBack,
              ),
            Expanded(
              child: Text(
                videoTitle,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: StudioColors.textPrimary,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            // 居中模式胶囊：[ 影院 | 工作室 ]
            Container(
              height: 32,
              padding: const EdgeInsets.all(2.5),
              decoration: BoxDecoration(
                color: StudioColors.chromeFill,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: StudioColors.chromeOutlineStrong,
                  width: 0.8,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  _buildModePill(
                    target: VimpoPlayerMode.cinema,
                    label: '影院',
                    icon: Icons.movie_outlined,
                  ),
                  _buildModePill(
                    target: VimpoPlayerMode.studio,
                    label: '工作室',
                    icon: Icons.tune_rounded,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                reverse: true,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    if (onOpenNetworkStream != null)
                      IconButton(
                        key: const Key('videoOpenStream'),
                        tooltip: '打开网络地址',
                        icon: Icon(
                          Icons.wifi_tethering,
                          size: 18,
                          color: StudioColors.warmTextTertiary,
                        ),
                        onPressed: onOpenNetworkStream,
                      ),
                    if (onImportSubtitle != null)
                      IconButton(
                        tooltip: '导入字幕',
                        icon: Icon(
                          Icons.subtitles_outlined,
                          size: 18,
                          color: StudioColors.warmTextTertiary,
                        ),
                        onPressed: onImportSubtitle,
                      ),
                    if (onEncodeHardSubtitles != null)
                      IconButton(
                        tooltip: '压制硬字幕',
                        icon: Icon(
                          Icons.movie_filter_outlined,
                          size: 18,
                          color: StudioColors.warmTextTertiary,
                        ),
                        onPressed: onEncodeHardSubtitles,
                      ),
                    if (onExport != null)
                      IconButton(
                        key: const Key('playerExportButton'),
                        tooltip: '导出字幕',
                        icon: Icon(
                          Icons.download_rounded,
                          size: 18,
                          color: StudioColors.warmTextTertiary,
                        ),
                        onPressed: onExport,
                      ),
                    if (onSaveProject != null)
                      IconButton(
                        key: const Key('playerSaveButton'),
                        tooltip: '保存项目',
                        icon: Icon(
                          Icons.save_outlined,
                          size: 18,
                          color: StudioColors.warmTextTertiary,
                        ),
                        onPressed: onSaveProject,
                      ),
                    if (recentProjects.isNotEmpty)
                      PopupMenuButton<String>(
                        key: const Key('recentProjects'),
                        tooltip: '最近项目',
                        icon: Icon(
                          Icons.history_rounded,
                          size: 18,
                          color: StudioColors.warmTextTertiary,
                        ),
                        onSelected: onOpenRecentProject,
                        itemBuilder: (BuildContext context) {
                          return recentProjects.map((String path) {
                            final String name = path.split('/').last.split('\\').last;
                            return PopupMenuItem<String>(
                              value: path,
                              child: Text(name, style: const TextStyle(fontSize: 12)),
                            );
                          }).toList();
                        },
                      ),
                    if (onDiagnostics != null)
                      IconButton(
                        key: const Key('performanceDiagnostics'),
                        tooltip: '性能诊断报告',
                        icon: Icon(
                          Icons.speed_rounded,
                          size: 18,
                          color: StudioColors.warmTextTertiary,
                        ),
                        onPressed: onDiagnostics,
                      ),
                    if (historyAvailable && onHistory != null)
                      IconButton(
                        key: const Key('performanceHistory'),
                        tooltip: '性能历史',
                        icon: Icon(
                          Icons.timeline_rounded,
                          size: 18,
                          color: StudioColors.warmTextTertiary,
                        ),
                        onPressed: onHistory,
                      ),
                    if (showMultiTrackEditor && onOpenMultiTrackEditor != null)
                      IconButton(
                        key: const Key('playerOpenEditor'),
                        tooltip: '多轨剪辑',
                        icon: Icon(
                          Icons.content_cut_rounded,
                          size: 18,
                          color: StudioColors.warmTextTertiary,
                        ),
                        onPressed: onOpenMultiTrackEditor,
                      ),
                    if (onSettings != null)
                      IconButton(
                        tooltip: '设置',
                        icon: Icon(
                          Icons.settings_outlined,
                          size: 18,
                          color: StudioColors.warmTextTertiary,
                        ),
                        onPressed: onSettings,
                      ),
                    if (onShowInfo != null)
                      IconButton(
                        tooltip: '影片信息',
                        icon: Icon(
                          Icons.info_outline_rounded,
                          size: 18,
                          color: StudioColors.warmTextTertiary,
                        ),
                        onPressed: onShowInfo,
                      ),
                    IconButton(
                      tooltip: sidebarOpen ? '收起侧栏' : '展开侧栏',
                      icon: Icon(
                        sidebarOpen
                            ? Icons.view_sidebar_rounded
                            : Icons.view_sidebar_outlined,
                        size: 18,
                        color: sidebarOpen
                            ? StudioColors.primary
                            : StudioColors.warmTextTertiary,
                      ),
                      onPressed: onToggleSidebar,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildModePill({
    required VimpoPlayerMode target,
    required String label,
    required IconData icon,
  }) {
    final bool selected = mode == target;
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: () => onModeChanged(target),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        decoration: BoxDecoration(
          color: selected ? StudioColors.primary : Colors.transparent,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(
              icon,
              size: 13,
              color: selected
                  ? StudioColors.onPrimary
                  : StudioColors.warmTextQuaternary,
            ),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: selected
                    ? StudioColors.onPrimary
                    : StudioColors.warmTextQuaternary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
