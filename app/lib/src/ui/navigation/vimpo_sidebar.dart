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
  recent,
  resume,
  favorites,
  nowPlaying, // 影片 -> 当前播放
  localImport, // 来源 -> 本地影片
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
    this.onModels,
    this.collapsed = false,
    this.onToggleCollapsed,
    this.messageCenterAction,
    this.mobileAxis,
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
  final VoidCallback? onModels;

  /// 窄窗口下收成图标导轨：条目只留图标（带悬浮提示），设置等入口依旧可达。
  final bool collapsed;

  /// 收起 / 展开切换；为空时不渲染开关按钮（纯展示场景）。
  final VoidCallback? onToggleCollapsed;

  /// 常驻消息通知中心入口（铃铛按钮）。
  final Widget? messageCenterAction;
  final Axis? mobileAxis;

  static double get _topTrafficLightGap =>
      defaultTargetPlatform == TargetPlatform.macOS ? 36 : 8;

  @override
  Widget build(BuildContext context) {
    AppThemeScope.maybeOf(context);
    if (mobileAxis != null) return _mobileBar(context, mobileAxis!);
    final double panelWidth = collapsed ? 64 : 184;
    return RepaintBoundary(
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        width: panelWidth,
        clipBehavior: Clip.hardEdge,
        decoration: BoxDecoration(
          color: StudioColors.surfaceSubtle,
          border: Border(right: BorderSide(color: StudioColors.border)),
        ),
        child: Align(
          child: collapsed
              ? OverflowBox(
                  minWidth: 64,
                  maxWidth: 64,
                  alignment: Alignment.centerLeft,
                  child: _buildRail(context),
                )
              : OverflowBox(
                  minWidth: 184,
                  maxWidth: 184,
                  alignment: Alignment.centerLeft,
                  child: _buildFull(context),
                ),
        ),
      ),
    );
  }

  Widget _mobileBar(BuildContext context, Axis axis) {
    final rail = axis == Axis.vertical;
    final tabs = [
      (VimpoNavSection.allVideos, CupertinoIcons.film, '影视库'),
      (VimpoNavSection.recent, CupertinoIcons.clock, '最近'),
      (VimpoNavSection.favorites, CupertinoIcons.heart, '收藏'),
      (VimpoNavSection.settings, CupertinoIcons.gear_alt, '设置'),
      (null, CupertinoIcons.ellipsis_circle, '更多'),
    ];
    final selected = tabs.any((item) => item.$1 == currentSection)
        ? currentSection
        : null;
    return Material(
      color: StudioColors.surfaceSubtle,
      child: SizedBox(
        width: rail ? 66 : null,
        height: rail ? null : 62,
        child: LayoutBuilder(
          builder: (context, box) {
            final labels = !rail || box.maxHeight >= 284;
            return Flex(
              direction: axis,
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (section, icon, caption) in tabs)
                  Flexible(
                    fit: rail ? FlexFit.loose : FlexFit.tight,
                    child: Semantics(
                      selected: selected == section,
                      button: true,
                      label: labels ? null : context.ui(caption),
                      child: InkWell(
                        key: Key('mobileNav_${section?.name ?? 'more'}'),
                        onTap: () => section == null
                            ? _showMobileMenu(context)
                            : onSectionChanged(section),
                        child: SizedBox(
                          height: rail ? 68 : null,
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Container(
                                width: 48,
                                height: 29,
                                decoration: BoxDecoration(
                                  color: section == selected
                                      ? StudioColors.primary.withValues(
                                          alpha: .16,
                                        )
                                      : null,
                                  borderRadius: BorderRadius.circular(16),
                                ),
                                child: Icon(
                                  icon,
                                  size: 21,
                                  color: section == selected
                                      ? StudioColors.primaryBright
                                      : StudioColors.textSecondary,
                                ),
                              ),
                              if (labels)
                                Flexible(
                                  child: Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                      3,
                                      2,
                                      3,
                                      0,
                                    ),
                                    child: FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: Text(
                                        context.ui(caption),
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w600,
                                          color: section == selected
                                              ? StudioColors.primaryBright
                                              : StudioColors.textSecondary,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  Future<void> _showMobileMenu(BuildContext context) async {
    final action = await showModalBottomSheet<VoidCallback>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: StudioColors.chromePanel,
      showDragHandle: true,
      builder: (sheet) {
        Widget item(
          IconData icon,
          String title,
          VoidCallback? tap, {
          String? detail,
          Widget? trailing,
        }) => ListTile(
          leading: Icon(icon, size: 22, color: StudioColors.textSecondary),
          title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: detail == null
              ? null
              : Text(detail, maxLines: 1, overflow: TextOverflow.ellipsis),
          trailing: trailing,
          onTap: tap == null ? null : () => Navigator.pop(sheet, tap),
        );
        return SafeArea(
          top: false,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                item(
                  CupertinoIcons.folder,
                  libraryName,
                  onSwitchLibrary,
                  detail:
                      '${context.ui('切换资料库')} · ${context.ui('库内 %1 项', [videoCount])}',
                  trailing: messageCenterAction,
                ),
                Divider(height: 1, color: StudioColors.border),
                for (final (section, icon, caption) in [
                  (
                    VimpoNavSection.nowPlaying,
                    CupertinoIcons.play_circle,
                    '当前播放',
                  ),
                  (
                    VimpoNavSection.resume,
                    CupertinoIcons.play_rectangle,
                    '继续观看',
                  ),
                  (
                    VimpoNavSection.localImport,
                    CupertinoIcons.folder_open,
                    '本地影片',
                  ),
                  (
                    VimpoNavSection.downloads,
                    CupertinoIcons.arrow_down_circle,
                    '下载',
                  ),
                ])
                  item(
                    icon,
                    context.ui(caption),
                    () => onSectionChanged(section),
                    detail:
                        section == VimpoNavSection.nowPlaying && hasActiveMedia
                        ? activeMediaTitle
                        : null,
                  ),
                if (onModels != null)
                  item(
                    CupertinoIcons.waveform,
                    context.ui('本地 AI 字幕'),
                    onModels,
                  ),
                if (onFeedback != null)
                  item(
                    CupertinoIcons.chat_bubble_text,
                    context.ui('反馈问题与建议'),
                    onFeedback,
                  ),
              ],
            ),
          ),
        );
      },
    );
    if (context.mounted) action?.call();
  }

  /// 完整侧栏：分组标题 + 文字条目。
  Widget _buildFull(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).height < 565;
    final settings = _buildNavItem(
      section: VimpoNavSection.settings,
      icon: currentSection == VimpoNavSection.settings
          ? CupertinoIcons.gear_alt_fill
          : CupertinoIcons.gear_alt,
      label: context.ui('设置'),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        const SizedBox(height: 6),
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
            borderRadius: BorderRadius.circular(StudioRadius.sm),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            hoverColor: StudioColors.glassHighlight,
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
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: StudioColors.textPrimary,
                          letterSpacing: -0.1,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        context.ui('库内 %1 项', <Object>[videoCount]),
                        style: TextStyle(
                          fontSize: 11,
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
              ..._collectionItems(context),
              _buildNavItem(
                section: VimpoNavSection.nowPlaying,
                icon: hasActiveMedia
                    ? CupertinoIcons.play_circle_fill
                    : CupertinoIcons.play_circle,
                label: context.ui('当前播放'),
                badge: !hasActiveMedia
                    ? null
                    : (isTranscribing
                          ? context.ui('转写中')
                          : (isPlaying ? context.ui('播放中') : context.ui('就绪'))),
              ),

              Divider(
                color: StudioColors.glassBorder,
                height: 18,
                indent: 8,
                endIndent: 8,
              ),
              _buildNavItem(
                section: VimpoNavSection.localImport,
                icon: currentSection == VimpoNavSection.localImport
                    ? CupertinoIcons.folder_fill
                    : CupertinoIcons.folder,
                label: context.ui('本地影片'),
              ),
              _buildNavItem(
                section: VimpoNavSection.downloads,
                icon: currentSection == VimpoNavSection.downloads
                    ? CupertinoIcons.cloud_download_fill
                    : CupertinoIcons.cloud_download,
                label: context.ui('下载'),
              ),

              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 10,
                ),
                child: Divider(color: StudioColors.glassBorder, height: 1),
              ),
              if (onModels != null && !compact)
                AppleInteractiveSurface(
                  key: const Key('libraryModels'),
                  borderRadius: BorderRadius.circular(7),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  onTap: onModels,
                  child: Row(
                    children: [
                      Icon(
                        CupertinoIcons.waveform,
                        size: 16,
                        color: StudioColors.textSecondary,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '字幕识别模型',
                        style: TextStyle(
                          fontSize: 13,
                          color: StudioColors.textPrimary,
                        ),
                      ),
                    ],
                  ),
                ),
              if (!compact) settings,
            ],
          ),
        ),
        if (compact)
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 0, 10, 6),
            child: Row(
              children: [
                Expanded(child: settings),
                if (onModels != null) _modelButton(),
                IconButton(
                  tooltip: context.ui('反馈问题与建议'),
                  icon: Icon(
                    CupertinoIcons.chat_bubble_text,
                    size: 16,
                    semanticLabel: context.ui('反馈问题与建议'),
                  ),
                  onPressed: onFeedback,
                ),
              ],
            ),
          )
        else
          Padding(
            padding: const EdgeInsets.all(12),
            child: AppleInteractiveSurface(
              borderRadius: BorderRadius.circular(StudioRadius.sm),
              padding: const EdgeInsets.all(10),
              hoverColor: StudioColors.glassHighlight,
              onTap: onFeedback,
              child: Row(
                children: <Widget>[
                  Icon(
                    CupertinoIcons.chat_bubble_text,
                    size: 16,
                    color: StudioColors.primary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          context.ui('反馈问题与建议'),
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: StudioColors.textPrimary,
                          ),
                        ),
                        Text(
                          context.ui('直接写给开发者'),
                          style: TextStyle(
                            fontSize: 11,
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
      ],
    );
  }

  Widget _modelButton() => IconButton(
    key: const Key('libraryModels'),
    tooltip: '字幕识别模型',
    visualDensity: VisualDensity.compact,
    onPressed: onModels,
    icon: const Icon(
      CupertinoIcons.waveform,
      size: 17,
      semanticLabel: '字幕识别模型',
    ),
  );

  /// 收纳态导轨：只留圆润图标 + 悬浮提示，顶部避开 macOS 红绿灯。
  Widget _buildRail(BuildContext context) {
    // 矮窗将设置和模型固定在滚动区外。极小窗口保留整组入口的滚动空间。
    final height = MediaQuery.sizeOf(context).height;
    final short = height < 480;
    final pinSettings = height >= 300 && height < 565;
    final settings = <Widget>[
      if (onModels != null) _modelButton(),
      _buildRailItem(
        section: VimpoNavSection.settings,
        icon: currentSection == VimpoNavSection.settings
            ? CupertinoIcons.gear_alt_fill
            : CupertinoIcons.gear_alt,
        label: context.ui('设置'),
      ),
    ];
    final secondary = <Widget>[
      if (messageCenterAction != null)
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: messageCenterAction!,
        ),
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Tooltip(
          message: context.ui('反馈问题与建议'),
          child: AppleInteractiveSurface(
            borderRadius: BorderRadius.circular(StudioRadius.sm),
            padding: const EdgeInsets.all(8),
            onTap: onFeedback,
            child: Icon(
              CupertinoIcons.chat_bubble_text,
              size: 17,
              color: StudioColors.primary,
            ),
          ),
        ),
      ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        SizedBox(height: _topTrafficLightGap),
        _buildToggleButton(context),
        const SizedBox(height: 8),
        Tooltip(
          message: libraryName,
          child: AppleInteractiveSurface(
            borderRadius: BorderRadius.circular(StudioRadius.sm),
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
              child: Icon(
                CupertinoIcons.play_rectangle_fill,
                semanticLabel: libraryName,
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
              ..._collectionItems(context),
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
                    ? CupertinoIcons.folder_fill
                    : CupertinoIcons.folder,
                label: context.ui('本地影片'),
              ),
              _buildRailItem(
                section: VimpoNavSection.downloads,
                icon: currentSection == VimpoNavSection.downloads
                    ? CupertinoIcons.cloud_download_fill
                    : CupertinoIcons.cloud_download,
                label: context.ui('下载'),
              ),
              _buildRailDivider(),
              if (!pinSettings) ...settings,
              if (short) ...secondary,
            ],
          ),
        ),
        if (pinSettings) ...settings,
        if (!short) ...secondary,
      ],
    );
  }

  Widget _buildRailDivider() {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Center(
        child: Container(width: 20, height: 1, color: StudioColors.glassBorder),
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
      key: ValueKey('sidebar-${section.name}'),
      padding: const EdgeInsets.symmetric(vertical: 1),
      child: Center(
        child: Tooltip(
          message: label,
          child: AppleInteractiveSurface(
            borderRadius: BorderRadius.circular(StudioRadius.sm),
            selected: isActive,
            selectedColor: StudioColors.primary,
            selectedBorder: Border.all(color: Colors.transparent, width: 0.8),
            onTap: () => onSectionChanged(section),
            child: SizedBox(
              width: 40,
              height: 38,
              child: Icon(
                icon,
                size: 17,
                semanticLabel: label,
                color: isActive
                    ? StudioColors.onPrimary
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
        semanticLabel: collapsed ? context.ui('展开边栏') : context.ui('收起边栏'),
        size: 16,
        color: collapsed ? StudioColors.primary : StudioColors.warmTextTertiary,
      ),
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
      visualDensity: VisualDensity.compact,
    );
  }

  // 同一组分类在宽窗显示名称，窄窗保留图标和悬浮提示。
  Iterable<Widget> _collectionItems(BuildContext context) sync* {
    for (final (section, icon, label) in [
      (VimpoNavSection.allVideos, CupertinoIcons.film, context.ui('全部影片')),
      (VimpoNavSection.recent, CupertinoIcons.clock, context.ui('最近播放')),
      (
        VimpoNavSection.resume,
        CupertinoIcons.play_rectangle,
        context.ui('继续观看'),
      ),
      (VimpoNavSection.favorites, CupertinoIcons.heart, context.ui('我的收藏')),
    ]) {
      yield collapsed
          ? _buildRailItem(section: section, icon: icon, label: label)
          : _buildNavItem(section: section, icon: icon, label: label);
    }
  }

  Widget _buildNavItem({
    required VimpoNavSection section,
    required IconData icon,
    required String label,
    String? badge,
  }) {
    final bool isActive = currentSection == section;

    return Padding(
      key: ValueKey('sidebar-${section.name}'),
      padding: const EdgeInsets.symmetric(vertical: 1),
      child: AppleInteractiveSurface(
        borderRadius: BorderRadius.circular(StudioRadius.sm),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        selected: isActive,
        selectedColor: StudioColors.primary,
        selectedBorder: Border.all(color: Colors.transparent, width: 0.8),
        onTap: () => onSectionChanged(section),
        child: Row(
          children: <Widget>[
            Icon(
              icon,
              size: 16,
              color: isActive
                  ? StudioColors.onPrimary
                  : StudioColors.warmTextTertiary,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: isActive ? FontWeight.w600 : FontWeight.w400,
                  color: isActive
                      ? StudioColors.onPrimary
                      : StudioColors.textPrimary,
                ),
              ),
            ),
            if (badge != null)
              Text(
                badge,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: isActive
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
