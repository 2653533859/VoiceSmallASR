/// macOS 原生深色持久侧边栏（对齐 Vimpo NavigationSplitView Sidebar 规范）。
library;

import 'package:flutter/material.dart';
import 'package:vsasr_app/src/settings/ui_strings.dart';
import 'package:vsasr_app/src/ui/theme/studio_theme.dart';

enum VimpoNavSection {
  allVideos, // 影片 -> 全部影片
  nowPlaying, // 影片 -> 当前播放
  localImport, // 来源 -> 本地导入
  downloads, // 来源 -> 下载
  generalSettings, // 设置 -> 通用
  speechSettings, // 设置 -> 语音识别
  aiSettings, // 设置 -> AI 服务
  translateSettings, // 设置 -> 翻译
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

  @override
  Widget build(BuildContext context) {
    return Container(
      width: collapsed ? 56 : 220,
      decoration: BoxDecoration(
        color: StudioColors.chromePanel,
        border: Border(
          right: BorderSide(color: StudioColors.chromeFill, width: 1),
        ),
      ),
      child: collapsed ? _buildRail(context) : _buildFull(context),
    );
  }

  /// 完整侧栏：分组标题 + 文字条目。
  Widget _buildFull(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        if (onToggleCollapsed != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 10, 6),
            child: Row(children: <Widget>[const Spacer(), _buildToggleButton(context)]),
          )
        else
          const SizedBox(height: 12),
        // 顶部资料库选择卡片
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: onSwitchLibrary,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              decoration: BoxDecoration(
                color: StudioColors.chromeCard,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: StudioColors.chromeOutline, width: 0.8),
              ),
              child: Row(
                children: <Widget>[
                  Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      color: StudioColors.primary,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: const Icon(
                      Icons.movie_filter_rounded,
                      size: 16,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(width: 8),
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
                    Icons.unfold_more_rounded,
                    size: 16,
                    color: StudioColors.warmTextTertiary,
                  ),
                ],
              ),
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
                icon: Icons.movie_outlined,
                label: context.ui('全部影片'),
                badge: '$videoCount',
              ),
              if (hasActiveMedia) ...<Widget>[
                const SizedBox(height: 3),
                _buildNavItem(
                  section: VimpoNavSection.nowPlaying,
                  icon: Icons.play_circle_filled_rounded,
                  label: context.ui('当前播放'),
                  badge: isTranscribing
                      ? context.ui('转写中')
                      : (isPlaying ? context.ui('播放中') : context.ui('就绪')),
                ),
              ],

              const SizedBox(height: 12),
              // 分组：来源
              _buildSectionHeader(context.ui('来源')),
              _buildNavItem(
                section: VimpoNavSection.localImport,
                icon: Icons.move_to_inbox_outlined,
                label: context.ui('本地导入'),
              ),
              _buildNavItem(
                section: VimpoNavSection.downloads,
                icon: Icons.cloud_download_outlined,
                label: context.ui('下载'),
              ),

              const SizedBox(height: 12),
              // 分组：设置
              _buildSectionHeader(context.ui('设置')),
              _buildNavItem(
                section: VimpoNavSection.generalSettings,
                icon: Icons.settings_outlined,
                label: context.ui('通用'),
              ),
              _buildNavItem(
                section: VimpoNavSection.speechSettings,
                icon: Icons.graphic_eq_rounded,
                label: context.ui('语音识别'),
              ),
              _buildNavItem(
                section: VimpoNavSection.aiSettings,
                icon: Icons.auto_awesome_outlined,
                label: context.ui('AI 服务'),
              ),
              _buildNavItem(
                section: VimpoNavSection.translateSettings,
                icon: Icons.translate_rounded,
                label: context.ui('翻译'),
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

  /// 收纳态导轨：只留图标 + 悬浮提示，宽度 56，设置等入口依旧可达。
  Widget _buildRail(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        const SizedBox(height: 8),
        _buildToggleButton(context),
        const SizedBox(height: 8),
        Tooltip(
          message: libraryName,
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: onSwitchLibrary,
            child: Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                color: StudioColors.primary,
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Icon(
                Icons.movie_filter_rounded,
                size: 17,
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
                icon: Icons.movie_outlined,
                label: context.ui('全部影片'),
              ),
              if (hasActiveMedia)
                _buildRailItem(
                  section: VimpoNavSection.nowPlaying,
                  icon: Icons.play_circle_filled_rounded,
                  label: context.ui('当前播放'),
                ),
              _buildRailDivider(),
              _buildRailItem(
                section: VimpoNavSection.localImport,
                icon: Icons.move_to_inbox_outlined,
                label: context.ui('本地导入'),
              ),
              _buildRailItem(
                section: VimpoNavSection.downloads,
                icon: Icons.cloud_download_outlined,
                label: context.ui('下载'),
              ),
              _buildRailDivider(),
              _buildRailItem(
                section: VimpoNavSection.generalSettings,
                icon: Icons.settings_outlined,
                label: context.ui('通用'),
              ),
              _buildRailItem(
                section: VimpoNavSection.speechSettings,
                icon: Icons.graphic_eq_rounded,
                label: context.ui('语音识别'),
              ),
              _buildRailItem(
                section: VimpoNavSection.aiSettings,
                icon: Icons.auto_awesome_outlined,
                label: context.ui('AI 服务'),
              ),
              _buildRailItem(
                section: VimpoNavSection.translateSettings,
                icon: Icons.translate_rounded,
                label: context.ui('翻译'),
              ),
            ],
          ),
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
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () => onSectionChanged(section),
            child: Container(
              width: 38,
              height: 34,
              decoration: BoxDecoration(
                color: isActive ? StudioColors.primaryFocus : Colors.transparent,
                borderRadius: BorderRadius.circular(8),
                border: isActive
                    ? Border.all(color: StudioColors.primaryWash, width: 0.8)
                    : null,
              ),
              child: Icon(
                icon,
                size: 16,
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
        collapsed ? Icons.view_sidebar_outlined : Icons.view_sidebar_rounded,
        size: 16,
        color: StudioColors.warmTextTertiary,
      ),
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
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
      padding: const EdgeInsets.symmetric(vertical: 1.5),
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: () => onSectionChanged(section),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6.5),
          decoration: BoxDecoration(
            color: isActive ? StudioColors.primaryFocus : Colors.transparent,
            borderRadius: BorderRadius.circular(6),
            border: isActive
                ? Border.all(color: StudioColors.primaryWash, width: 0.8)
                : null,
          ),
          child: Row(
            children: <Widget>[
              Icon(
                icon,
                size: 16,
                color: isActive ? StudioColors.primaryBright : StudioColors.warmTextTertiary,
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
                    color: isActive ? StudioColors.onPrimarySubtle : StudioColors.warmTextSecondary,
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
      ),
    );
  }
}
