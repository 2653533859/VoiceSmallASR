/// macOS 原生深色持久侧边栏（对齐 Vimpo NavigationSplitView Sidebar 规范）。
library;

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:vsasr_app/src/settings/ui_strings.dart';
import 'package:vsasr_app/src/ui/app.dart';
import 'package:vsasr_app/src/ui/theme/apple_glass.dart';
import 'package:vsasr_app/src/ui/theme/studio_theme.dart';

enum VimpoNavSection {
  allVideos, // 影片 -> 全部影片
  nowPlaying, // 影片 -> 当前播放
  localImport, // 来源 -> 本地导入
  downloads, // 来源 -> 下载
  settings, // 设置 -> 统一设置中心
}

class VimpoSidebar extends StatelessWidget {
  const VimpoSidebar({
    super.key,
    required this.currentSection,
    required this.onSectionChanged,
    this.libraryName = '影视库',
    this.videoCount = 36,
    this.hasActiveMedia = false,
    this.activeMediaTitle,
    this.isPlaying = false,
    this.isTranscribing = false,
    this.onSwitchLibrary,
    this.onFeedback,
    this.collapsed = false,
    this.onToggleCollapsed,
    this.messageCenterAction,
  });

  final VimpoNavSection currentSection;
  final ValueChanged<VimpoNavSection> onSectionChanged;
  final String libraryName;
  final int videoCount;
  final bool hasActiveMedia;
  final String? activeMediaTitle;
  final bool isPlaying;
  final bool isTranscribing;
  final VoidCallback? onSwitchLibrary;
  final VoidCallback? onFeedback;

  /// 窄窗口下收成图标导轨：条目只留图标（带悬浮提示），设置等入口依旧可达。
  final bool collapsed;

  /// 收起 / 展开切换；为空时不渲染开关按钮（纯展示场景）。
  final VoidCallback? onToggleCollapsed;

  /// 常驻消息通知中心入口（铃铛按钮）。
  final Widget? messageCenterAction;

  static double get _topTrafficLightGap =>
      defaultTargetPlatform == TargetPlatform.macOS ? 28 : 8;

  @override
  Widget build(BuildContext context) {
    AppThemeScope.maybeOf(context);
    final double panelWidth = collapsed ? 64 : 224;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      width: panelWidth + 10,
      padding: const EdgeInsets.fromLTRB(10, 10, 0, 10),
      child: AppleGlassSurface(
        borderRadius: BorderRadius.circular(18),
        blurSigma: 26,
        border: Border.all(color: StudioColors.glassBorder, width: 0.9),
        child: collapsed
            ? OverflowBox(
                minWidth: 64,
                maxWidth: 64,
                alignment: Alignment.centerLeft,
                child: _buildRail(context),
              )
            : OverflowBox(
                minWidth: 224,
                maxWidth: 224,
                alignment: Alignment.centerLeft,
                child: _buildFull(context),
              ),
      ),
    );
  }

  /// 完整侧栏：分组标题 + 文字条目。
  Widget _buildFull(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        SizedBox(height: _topTrafficLightGap),
        if (onToggleCollapsed != null || messageCenterAction != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 10, 6),
            child: Row(
              children: <Widget>[
                const Spacer(),
                ?messageCenterAction,
                _buildToggleButton(context),
              ],
            ),
          )
        else
          const SizedBox(height: 4),
        // 顶部资料库选择卡片
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: AppleInteractiveSurface(
            borderRadius: BorderRadius.circular(12),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            hoverColor: StudioColors.glassHighlight,
            border: Border.all(color: StudioColors.glassBorder, width: 0.8),
            onTap: onSwitchLibrary,
            child: Row(
              children: <Widget>[
                Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: <Color>[
                        StudioColors.primaryBright,
                        StudioColors.primary,
                      ],
                    ),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: const Icon(
                    CupertinoIcons.play_rectangle_fill,
                    size: 15,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        libraryName,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: StudioColors.textPrimary,
                          letterSpacing: -0.1,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        context.ui('%1 部影片', <Object>[videoCount]),
                        style: TextStyle(
                          fontSize: 10.5,
                          color: StudioColors.warmTextTertiary,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  CupertinoIcons.chevron_up_chevron_down,
                  size: 13,
                  color: StudioColors.warmTextTertiary,
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),

        // 中部导航列表
        Expanded(
          child: ListView(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            children: <Widget>[
              // 分组：影片
              _buildSectionHeader(context.ui('影片')),
              _buildNavItem(
                section: VimpoNavSection.allVideos,
                icon: currentSection == VimpoNavSection.allVideos
                    ? CupertinoIcons.film_fill
                    : CupertinoIcons.film,
                label: context.ui('全部影片'),
                badge: '$videoCount',
              ),
              const SizedBox(height: 3),
              _buildNavItem(
                section: VimpoNavSection.nowPlaying,
                icon: hasActiveMedia
                    ? CupertinoIcons.play_circle_fill
                    : CupertinoIcons.play_circle,
                label: context.ui('当前播放'),
                badge: !hasActiveMedia
                    ? context.ui('待命')
                    : (isTranscribing
                        ? context.ui('转写中')
                        : (isPlaying ? context.ui('播放中') : context.ui('就绪'))),
              ),

              const SizedBox(height: 12),
              // 分组：来源
              _buildSectionHeader(context.ui('来源')),
              _buildNavItem(
                section: VimpoNavSection.localImport,
                icon: currentSection == VimpoNavSection.localImport
                    ? CupertinoIcons.tray_arrow_down_fill
                    : CupertinoIcons.tray_arrow_down,
                label: context.ui('本地导入'),
              ),
              _buildNavItem(
                section: VimpoNavSection.downloads,
                icon: currentSection == VimpoNavSection.downloads
                    ? CupertinoIcons.cloud_download_fill
                    : CupertinoIcons.cloud_download,
                label: context.ui('下载'),
              ),

              const SizedBox(height: 12),
              // 分组：设置
              _buildSectionHeader(context.ui('设置')),
              _buildNavItem(
                section: VimpoNavSection.settings,
                icon: currentSection == VimpoNavSection.settings
                    ? CupertinoIcons.gear_alt_fill
                    : CupertinoIcons.gear_alt,
                label: context.ui('设置'),
              ),
            ],
          ),
        ),

        // 底部固定卡片：反馈问题与建议
        Padding(
          padding: EdgeInsets.all(12),
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: onFeedback,
            child: Container(
              padding: EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: StudioColors.chromeCard,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: StudioColors.chromeOutline, width: 0.8),
              ),
              child: Row(
                children: <Widget>[
                  Icon(
                    Icons.chat_bubble_outline_rounded,
                    size: 16,
                    color: StudioColors.primary,
                  ),
                  SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          context.ui('反馈问题与建议'),
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: StudioColors.textPrimary,
                          ),
                        ),
                        Text(
                          context.ui('直接写给开发者'),
                          style: TextStyle(
                            fontSize: 10,
                            color: StudioColors.warmTextTertiary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// 收纳态导轨：只留圆润图标 + 悬浮提示，顶部避开 macOS 红绿灯。
  Widget _buildRail(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        SizedBox(height: _topTrafficLightGap),
        _buildToggleButton(context),
        const SizedBox(height: 8),
        Tooltip(
          message: libraryName,
          child: AppleInteractiveSurface(
            borderRadius: BorderRadius.circular(11),
            onTap: onSwitchLibrary,
            child: Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: <Color>[
                    StudioColors.primaryBright,
                    StudioColors.primary,
                  ],
                ),
                borderRadius: BorderRadius.circular(11),
              ),
              child: const Icon(
                CupertinoIcons.play_rectangle_fill,
                size: 16,
                color: Colors.white,
              ),
            ),
          ),
        ),
        const SizedBox(height: 10),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.symmetric(vertical: 2),
            children: <Widget>[
              _buildRailItem(
                section: VimpoNavSection.allVideos,
                icon: currentSection == VimpoNavSection.allVideos
                    ? CupertinoIcons.film_fill
                    : CupertinoIcons.film,
                label: context.ui('全部影片'),
              ),
              _buildRailItem(
                section: VimpoNavSection.nowPlaying,
                icon: hasActiveMedia
                    ? CupertinoIcons.play_circle_fill
                    : CupertinoIcons.play_circle,
                label: context.ui('当前播放'),
              ),
              _buildRailDivider(),
              _buildRailItem(
                section: VimpoNavSection.localImport,
                icon: currentSection == VimpoNavSection.localImport
                    ? CupertinoIcons.tray_arrow_down_fill
                    : CupertinoIcons.tray_arrow_down,
                label: context.ui('本地导入'),
              ),
              _buildRailItem(
                section: VimpoNavSection.downloads,
                icon: currentSection == VimpoNavSection.downloads
                    ? CupertinoIcons.cloud_download_fill
                    : CupertinoIcons.cloud_download,
                label: context.ui('下载'),
              ),
              _buildRailDivider(),
              _buildRailItem(
                section: VimpoNavSection.settings,
                icon: currentSection == VimpoNavSection.settings
                    ? CupertinoIcons.gear_alt_fill
                    : CupertinoIcons.gear_alt,
                label: context.ui('设置'),
              ),
            ],
          ),
        ),
        if (messageCenterAction != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: messageCenterAction!,
          ),
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Tooltip(
            message: context.ui('反馈问题与建议'),
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: onFeedback,
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Icon(
                  Icons.chat_bubble_outline_rounded,
                  size: 17,
                  color: StudioColors.primary,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildRailDivider() {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Center(
        child: Container(width: 20, height: 1, color: StudioColors.chromeOutline),
      ),
    );
  }

  Widget _buildRailItem({
    required VimpoNavSection section,
    required IconData icon,
    required String label,
  }) {
    final bool isActive = currentSection == section;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Center(
        child: Tooltip(
          message: label,
          child: AppleInteractiveSurface(
            borderRadius: BorderRadius.circular(12),
            selected: isActive,
            selectedColor: StudioColors.primary.withValues(alpha: 0.16),
            selectedBorder: Border.all(
              color: StudioColors.primary.withValues(alpha: 0.28),
              width: 0.8,
            ),
            onTap: () => onSectionChanged(section),
            child: SizedBox(
              width: 40,
              height: 38,
              child: Icon(
                icon,
                size: 17,
                color: isActive
                    ? StudioColors.primaryBright
                    : StudioColors.warmTextTertiary,
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 收起 / 展开开关；未注入回调时不渲染（纯展示场景）。
  Widget _buildToggleButton(BuildContext context) {
    final VoidCallback? toggle = onToggleCollapsed;
    if (toggle == null) return const SizedBox.shrink();
    return IconButton(
      tooltip: collapsed ? context.ui('展开边栏') : context.ui('收起边栏'),
      onPressed: toggle,
      icon: Icon(
        CupertinoIcons.sidebar_left,
        size: 16,
        color: collapsed ? StudioColors.primary : StudioColors.warmTextTertiary,
      ),
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
      visualDensity: VisualDensity.compact,
    );
  }

  Widget _buildSectionHeader(String title) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 4),
      child: Text(
        title,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
          color: StudioColors.warmTextPlaceholder,
          letterSpacing: 0.2,
        ),
      ),
    );
  }

  Widget _buildNavItem({
    required VimpoNavSection section,
    required IconData icon,
    required String label,
    String? badge,
  }) {
    final bool isActive = currentSection == section;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: AppleInteractiveSurface(
        borderRadius: BorderRadius.circular(11),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7.5),
        selected: isActive,
        selectedColor: StudioColors.primary.withValues(alpha: 0.16),
        selectedBorder: Border.all(
          color: StudioColors.primary.withValues(alpha: 0.28),
          width: 0.8,
        ),
        onTap: () => onSectionChanged(section),
        child: Row(
          children: <Widget>[
            Icon(
              icon,
              size: 16,
              color: isActive
                  ? StudioColors.primaryBright
                  : StudioColors.warmTextTertiary,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: isActive ? FontWeight.w700 : FontWeight.w500,
                  color: isActive
                      ? StudioColors.onPrimarySubtle
                      : StudioColors.warmTextSecondary,
                ),
              ),
            ),
            if (badge != null)
              Text(
                badge,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: StudioColors.warmTextQuaternary,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
