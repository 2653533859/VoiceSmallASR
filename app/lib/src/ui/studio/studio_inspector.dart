/// 工作室审查面板（对齐 Vimpo StudioInspector 规范：样式 Tab + AI 建议 Tab）。
library;

import 'package:flutter/material.dart';
import 'package:vsasr_app/src/ui/theme/studio_theme.dart';

/// 字幕图层排版顺序。
enum SubtitleStackOrder {
  originalOnTop,    // 原文在上
  translationOnTop, // 译文在上
  translationOnly,  // 只要译文
}

/// 工作室字幕样式参数模型。
class StudioStyleConfig {
  const StudioStyleConfig({
    this.fontSize = 20.0,
    this.fontFamily = 'System',
    this.order = SubtitleStackOrder.originalOnTop,
    this.hasBackgroundBox = true,
    this.hasStroke = false,
    this.bottomOffset = 48.0,
  });

  final double fontSize;
  final String fontFamily;
  final SubtitleStackOrder order;
  final bool hasBackgroundBox;
  final bool hasStroke;
  final double bottomOffset;

  StudioStyleConfig copyWith({
    double? fontSize,
    String? fontFamily,
    SubtitleStackOrder? order,
    bool? hasBackgroundBox,
    bool? hasStroke,
    double? bottomOffset,
  }) {
    return StudioStyleConfig(
      fontSize: fontSize ?? this.fontSize,
      fontFamily: fontFamily ?? this.fontFamily,
      order: order ?? this.order,
      hasBackgroundBox: hasBackgroundBox ?? this.hasBackgroundBox,
      hasStroke: hasStroke ?? this.hasStroke,
      bottomOffset: bottomOffset ?? this.bottomOffset,
    );
  }
}

/// AI 片段建议条目。
class ClipSuggestion {
  const ClipSuggestion({
    required this.id,
    required this.title,
    required this.start,
    required this.end,
    required this.summary,
    this.score = 5,
  });

  final String id;
  final String title;
  final double start;
  final double end;
  final String summary;
  final int score;
}

class StudioInspector extends StatefulWidget {
  const StudioInspector({
    super.key,
    required this.style,
    required this.onStyleChanged,
    this.suggestions = const <ClipSuggestion>[],
    this.onSelectSuggestion,
    this.onGenerateSuggestions,
    this.isGenerating = false,
  });

  final StudioStyleConfig style;
  final ValueChanged<StudioStyleConfig> onStyleChanged;
  final List<ClipSuggestion> suggestions;
  final ValueChanged<ClipSuggestion>? onSelectSuggestion;
  final VoidCallback? onGenerateSuggestions;
  final bool isGenerating;

  @override
  State<StudioInspector> createState() => _StudioInspectorState();
}

class _StudioInspectorState extends State<StudioInspector>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController =
      TabController(length: 2, vsync: this);

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: StudioColors.surface,
      child: Container(
        width: 300,
        decoration: const BoxDecoration(
          border: Border(
            left: BorderSide(color: StudioColors.border, width: 1),
          ),
        ),
      child: Column(
        children: <Widget>[
          // 顶部选项卡
          Container(
            height: 40,
            decoration: const BoxDecoration(
              color: StudioColors.surfaceElevated,
              border: Border(
                bottom: BorderSide(color: StudioColors.border, width: 0.8),
              ),
            ),
            child: TabBar(
              controller: _tabController,
              indicatorSize: TabBarIndicatorSize.tab,
              indicatorColor: StudioColors.primary,
              labelColor: StudioColors.primary,
              unselectedLabelColor: StudioColors.textSecondary,
              labelStyle: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
              tabs: const <Widget>[
                Tab(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Icon(Icons.palette_outlined, size: 14),
                      SizedBox(width: 6),
                      Text('字幕样式'),
                    ],
                  ),
                ),
                Tab(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Icon(Icons.auto_awesome_rounded, size: 14),
                      SizedBox(width: 6),
                      Text('AI 建议'),
                    ],
                  ),
                ),
              ],
            ),
          ),
          // 选项卡内容区
          Expanded(
            child: TabBarView(
              controller: _tabController,
              children: <Widget>[
                _buildStyleTab(),
                _buildSuggestionsTab(),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

  Widget _buildStyleTab() {
    final StudioStyleConfig current = widget.style;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        const Text(
          '排版与层级',
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: StudioColors.textPrimary,
          ),
        ),
        const SizedBox(height: 8),
        SegmentedButton<SubtitleStackOrder>(
          segments: const <ButtonSegment<SubtitleStackOrder>>[
            ButtonSegment<SubtitleStackOrder>(
              value: SubtitleStackOrder.originalOnTop,
              label: Text('原文在上', style: TextStyle(fontSize: 11)),
            ),
            ButtonSegment<SubtitleStackOrder>(
              value: SubtitleStackOrder.translationOnTop,
              label: Text('译文在上', style: TextStyle(fontSize: 11)),
            ),
            ButtonSegment<SubtitleStackOrder>(
              value: SubtitleStackOrder.translationOnly,
              label: Text('只要译文', style: TextStyle(fontSize: 11)),
            ),
          ],
          selected: <SubtitleStackOrder>{current.order},
          onSelectionChanged: (Set<SubtitleStackOrder> selected) {
            widget.onStyleChanged(current.copyWith(order: selected.first));
          },
        ),
        const SizedBox(height: 16),
        const Text(
          '字号大小',
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: StudioColors.textPrimary,
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: <Widget>[
            Text(
              '${current.fontSize.toInt()} px',
              style: const TextStyle(
                fontSize: 12,
                color: StudioColors.textSecondary,
                fontFamily: 'monospace',
              ),
            ),
            Expanded(
              child: Slider(
                value: current.fontSize,
                min: 14,
                max: 36,
                divisions: 11,
                label: '${current.fontSize.toInt()}',
                onChanged: (double val) {
                  widget.onStyleChanged(current.copyWith(fontSize: val));
                },
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        const Text(
          '底框与描边',
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: StudioColors.textPrimary,
          ),
        ),
        const SizedBox(height: 6),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: const Text('半透明文字底框', style: TextStyle(fontSize: 12.5)),
          value: current.hasBackgroundBox,
          onChanged: (bool val) {
            widget.onStyleChanged(current.copyWith(hasBackgroundBox: val));
          },
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: const Text('字体描边', style: TextStyle(fontSize: 12.5)),
          value: current.hasStroke,
          onChanged: (bool val) {
            widget.onStyleChanged(current.copyWith(hasStroke: val));
          },
        ),
        const SizedBox(height: 12),
        const Text(
          '距底部高度',
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: StudioColors.textPrimary,
          ),
        ),
        Row(
          children: <Widget>[
            Text(
              '${current.bottomOffset.toInt()} px',
              style: const TextStyle(
                fontSize: 12,
                color: StudioColors.textSecondary,
                fontFamily: 'monospace',
              ),
            ),
            Expanded(
              child: Slider(
                value: current.bottomOffset,
                min: 20,
                max: 120,
                onChanged: (double val) {
                  widget.onStyleChanged(current.copyWith(bottomOffset: val));
                },
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildSuggestionsTab() {
    if (widget.isGenerating) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            CircularProgressIndicator(strokeWidth: 2.4),
            SizedBox(height: 12),
            Text(
              '正在根据字幕分析精彩片段…',
              style: TextStyle(fontSize: 12, color: StudioColors.textMuted),
            ),
          ],
        ),
      );
    }

    if (widget.suggestions.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const Icon(
                Icons.lightbulb_outline_rounded,
                size: 36,
                color: StudioColors.textMuted,
              ),
              const SizedBox(height: 12),
              const Text(
                'AI 找精彩片段',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: StudioColors.textPrimary,
                ),
              ),
              const SizedBox(height: 4),
              const Text(
                '从字幕内容中挑选能单独发布的精彩片段，一键收进剪辑轨道',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 11.5, color: StudioColors.textMuted),
              ),
              const SizedBox(height: 16),
              FilledButton.tonalIcon(
                onPressed: widget.onGenerateSuggestions,
                icon: const Icon(Icons.auto_awesome_rounded, size: 15),
                label: const Text('开始挑片段'),
              ),
            ],
          ),
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.all(12),
      itemCount: widget.suggestions.length,
      itemBuilder: (BuildContext context, int index) {
        final ClipSuggestion item = widget.suggestions[index];
        final String durationText =
            '${item.start.toStringAsFixed(1)}s → ${item.end.toStringAsFixed(1)}s';
        return Card(
          margin: const EdgeInsets.only(bottom: 10),
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
            side: const BorderSide(color: StudioColors.border, width: 0.8),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () => widget.onSelectSuggestion?.call(item),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          item.title,
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: StudioColors.textPrimary,
                          ),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 1.5,
                        ),
                        decoration: BoxDecoration(
                          color: StudioColors.primarySubtle,
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          durationText,
                          style: const TextStyle(
                            fontSize: 10,
                            color: StudioColors.primary,
                            fontFamily: 'monospace',
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    item.summary,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: StudioColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
