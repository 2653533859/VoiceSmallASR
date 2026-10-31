/// macOS 原生深色持久侧边栏（对齐 Vimpo NavigationSplitView Sidebar 规范）。
library;

import 'package:flutter/material.dart';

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

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 220,
      decoration: const BoxDecoration(
        color: Color(0xFF191614),
        border: Border(
          right: BorderSide(color: Color(0xFF26211E), width: 1),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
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
                  color: const Color(0xFF211D1A),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: const Color(0xFF2E2824), width: 0.8),
                ),
                child: Row(
                  children: <Widget>[
                    Container(
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(
                        color: const Color(0xFFD97706),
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
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFFEDEDED),
                              letterSpacing: -0.1,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            '$videoCount 部影片',
                            style: const TextStyle(
                              fontSize: 10.5,
                              color: Color(0xFF9E968F),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Icon(
                      Icons.unfold_more_rounded,
                      size: 16,
                      color: Color(0xFF9E968F),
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
                _buildSectionHeader('影片'),
                _buildNavItem(
                  section: VimpoNavSection.allVideos,
                  icon: Icons.movie_outlined,
                  label: '全部影片',
                  badge: '$videoCount',
                ),
                if (hasActiveMedia) ...<Widget>[
                  const SizedBox(height: 3),
                  _buildNavItem(
                    section: VimpoNavSection.nowPlaying,
                    icon: Icons.play_circle_filled_rounded,
                    label: '当前播放',
                    badge: isTranscribing ? '转写中' : (isPlaying ? '播放中' : '就绪'),
                  ),
                ],

                const SizedBox(height: 12),
                // 分组：来源
                _buildSectionHeader('来源'),
                _buildNavItem(
                  section: VimpoNavSection.localImport,
                  icon: Icons.move_to_inbox_outlined,
                  label: '本地导入',
                ),
                _buildNavItem(
                  section: VimpoNavSection.downloads,
                  icon: Icons.cloud_download_outlined,
                  label: '下载',
                ),

                const SizedBox(height: 12),
                // 分组：设置
                _buildSectionHeader('设置'),
                _buildNavItem(
                  section: VimpoNavSection.generalSettings,
                  icon: Icons.settings_outlined,
                  label: '通用',
                ),
                _buildNavItem(
                  section: VimpoNavSection.speechSettings,
                  icon: Icons.graphic_eq_rounded,
                  label: '语音识别',
                ),
                _buildNavItem(
                  section: VimpoNavSection.aiSettings,
                  icon: Icons.auto_awesome_outlined,
                  label: 'AI 服务',
                ),
                _buildNavItem(
                  section: VimpoNavSection.translateSettings,
                  icon: Icons.translate_rounded,
                  label: '翻译',
                ),
              ],
            ),
          ),

          // 底部固定卡片：反馈问题与建议
          Padding(
            padding: const EdgeInsets.all(12),
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: onFeedback,
              child: Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: const Color(0xFF211D1A),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: const Color(0xFF2E2824), width: 0.8),
                ),
                child: const Row(
                  children: <Widget>[
                    Icon(
                      Icons.chat_bubble_outline_rounded,
                      size: 16,
                      color: Color(0xFFD97706),
                    ),
                    SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            '反馈问题与建议',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFFEDEDED),
                            ),
                          ),
                          Text(
                            '直接写给开发者',
                            style: TextStyle(
                              fontSize: 10,
                              color: Color(0xFF9E968F),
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
      ),
    );
  }

  Widget _buildSectionHeader(String title) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 4),
      child: Text(
        title,
        style: const TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
          color: Color(0xFF6B635B),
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
            color: isActive ? const Color(0xFF382A1C) : Colors.transparent,
            borderRadius: BorderRadius.circular(6),
            border: isActive
                ? Border.all(color: const Color(0x60D97706), width: 0.8)
                : null,
          ),
          child: Row(
            children: <Widget>[
              Icon(
                icon,
                size: 16,
                color: isActive ? const Color(0xFFF59E0B) : const Color(0xFF9E968F),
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
                    color: isActive ? const Color(0xFFFFFBEB) : const Color(0xFFD4CDC5),
                  ),
                ),
              ),
              if (badge != null)
                Text(
                  badge,
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF8A827A),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
