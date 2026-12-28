part of 'vimpo_player_view.dart';

PopupMenuItem<VoidCallback> _readerAction(
  String id,
  IconData icon,
  String label,
  VoidCallback action,
) => PopupMenuItem<VoidCallback>(
  key: Key(id),
  value: action,
  height: 34,
  child: Row(
    children: [
      Icon(icon, size: 15, color: StudioColors.textSecondary),
      const SizedBox(width: 10),
      Text(label, style: const TextStyle(fontSize: 13)),
    ],
  ),
);

extension _ReaderTools on _VimpoPlayerViewState {
  Widget _readerList({
    required int itemCount,
    required IndexedWidgetBuilder itemBuilder,
  }) {
    final split = _readerOrigin.split.clamp(0, itemCount);
    const center = Key('readerCenter');
    return CustomScrollView(
      key: _readerViewport,
      controller: _transcriptScroll,
      center: center,
      anchor: _readerOrigin.anchor,
      semanticChildCount: itemCount,
      slivers: [
        // 中心之前的列表反向生长。保留原始行号供辅助功能朗读。
        if (split > 0)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(8, 2, 8, 0),
            sliver: SliverList(
              delegate: SliverChildBuilderDelegate(
                (context, i) => itemBuilder(context, split - 1 - i),
                childCount: split,
                semanticIndexCallback: (_, i) => split - 1 - i,
              ),
            ),
          ),
        SliverPadding(
          key: center,
          padding: EdgeInsets.fromLTRB(8, split == 0 ? 2 : 0, 8, 8),
          sliver: SliverList(
            delegate: SliverChildBuilderDelegate(
              (context, i) => itemBuilder(context, split + i),
              childCount: itemCount - split,
              semanticIndexOffset: split,
            ),
          ),
        ),
      ],
    );
  }

  Widget _readerIcon(
    String id,
    String tooltip,
    IconData icon,
    VoidCallback? action,
  ) {
    return SizedBox.square(
      dimension: 28,
      child: IconButton(
        key: Key(id),
        tooltip: tooltip,
        onPressed: action,
        padding: EdgeInsets.zero,
        icon: Icon(icon, size: 14, semanticLabel: tooltip),
        color: StudioColors.textSecondary,
      ),
    );
  }

  List<Widget> _cueSteps() => [
    _readerIcon(
      'readerPreviousCue',
      '上一句 (⌥←)',
      CupertinoIcons.backward_end,
      () => _stepSentence(-1),
    ),
    _readerIcon(
      'readerNextCue',
      '下一句 (⌥→)',
      CupertinoIcons.forward_end,
      () => _stepSentence(1),
    ),
  ];

  Widget _quickExport(ValueChanged<String> save) => SizedBox.square(
    dimension: 28,
    child: PopupMenuButton<String>(
      key: const Key('readerQuickExport'),
      tooltip: '导出字幕文件…',
      padding: EdgeInsets.zero,
      icon: Icon(
        CupertinoIcons.tray_arrow_down,
        size: 15,
        color: StudioColors.primaryBright,
        semanticLabel: '导出字幕文件…',
      ),
      onSelected: save,
      itemBuilder: (_) => [
        for (final format in ['srt', 'vtt'])
          PopupMenuItem(
            key: Key('export-$format'),
            value: format,
            height: 34,
            child: Text('导出 ${format.toUpperCase()}…', style: const TextStyle(fontSize: 13)),
          ),
      ],
    ),
  );

  Widget _readingModeButton({bool iconOnly = false}) {
    final restore = _readingOriginal;
    final label = restore ? '恢复双语' : '画面仅原文';
    final detail = restore ? '恢复画面双语 (V)' : '画面只显示原文，文稿保留双语';
    final icon = restore
        ? CupertinoIcons.captions_bubble_fill
        : CupertinoIcons.captions_bubble;
    if (iconOnly) {
      return _readerIcon(
        'readerOriginal',
        detail,
        icon,
        _toggleReadingOriginal,
      );
    }
    return Tooltip(
      message: detail,
      child: TextButton(
        key: const Key('readerOriginal'),
        style: TextButton.styleFrom(
          foregroundColor: restore
              ? StudioColors.primaryBright
              : StudioColors.textSecondary,
          minimumSize: const Size(0, 28),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          padding: const EdgeInsets.symmetric(horizontal: 3),
          alignment: Alignment.centerLeft,
        ),
        onPressed: _toggleReadingOriginal,
        child: Row(
          children: [
            Icon(icon, size: 14),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11.5),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _trackInfo({bool inline = false}) {
    final result = _result!;
    final separate = result.unalignedTranslationCount != null;
    final showingDocument =
        !_readingOriginal &&
        _overlayMode != VideoSubtitleDisplayMode.off &&
        (_overlayMode == VideoSubtitleDisplayMode.bilingual ||
            !_subtitleModes.contains(VideoSubtitleDisplayMode.bilingual));
    final label = separate
        ? result.subtitleCount
        : '${showingDocument ? '当前字幕' : '文稿'}  $_currentLanguages';
    final style = TextStyle(fontSize: 11.5, color: StudioColors.textSecondary);
    return SizedBox(
      height: 29,
      child: Row(
        children: [
          Expanded(
            child: Tooltip(
              message: separate ? '$label\n时间码未对齐，仅配对起止时间一致的译文' : label,
              child: Text(
                label,
                key: const Key('readerLanguages'),
                style: style,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
          const SizedBox(width: 4),
          if (separate)
            Icon(
              CupertinoIcons.info_circle,
              size: 14,
              color: StudioColors.textMuted,
            )
          else
            Text(result.subtitleCount, style: style),
          if (!inline &&
              !separate &&
              result.length > 1 &&
              _controller.filePath != null &&
              _matches == null) ...[
            const SizedBox(width: 5),
            ..._cueSteps(),
          ],
        ],
      ),
    );
  }

  Widget _searchNavigation() {
    final total = _matches?.length ?? 0;
    final counter = _matchPosition < 0
        ? '共 $total 条'
        : '${_matchPosition + 1} / $total';
    return SizedBox(
      height: 29,
      child: Row(
        children: [
          Expanded(
            child: Text(
              _matches == null ? '已暂停跟随' : counter,
              key: const Key('readerMatchCount'),
              overflow: TextOverflow.ellipsis,
              maxLines: 1,
              style: TextStyle(
                fontSize: 11.5,
                fontFeatures: StudioTypography.tabularFigures,
                color: StudioColors.textSecondary,
              ),
            ),
          ),
          if (_matches != null) ...[
            _readerIcon(
              'readerPreviousMatch',
              '上一条匹配 (⇧↩)',
              CupertinoIcons.chevron_up,
              total == 0 ? null : () => _moveMatch(-1),
            ),
            _readerIcon(
              'readerNextMatch',
              '下一条匹配 (↩)',
              CupertinoIcons.chevron_down,
              total == 0 ? null : () => _moveMatch(1),
            ),
            const SizedBox(width: 5),
          ],
          TextButton(
            key: const Key('readerFollow'),
            onPressed: _returnToCurrent,
            style: TextButton.styleFrom(
              foregroundColor: StudioColors.primaryBright,
              padding: const EdgeInsets.symmetric(horizontal: 4),
              minimumSize: const Size(0, 26),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: const Text('回到当前句', style: TextStyle(fontSize: 12)),
          ),
        ],
      ),
    );
  }

  String get _offsetLabel {
    final seconds = _subtitleOffset.inMilliseconds / 1000;
    if (seconds == 0) return '0.0 秒';
    return '${seconds > 0 ? '延后 +' : '提前 −'}${seconds.abs().toStringAsFixed(1)} 秒';
  }

  Widget _timingControls() {
    final delay = _subtitleOffset.inMilliseconds;
    return SizedBox(
      height: 30,
      child: Row(
        children: [
          for (final step in [-1000, -100, 0, 100, 1000])
            Expanded(
              flex: step == 0
                  ? 4
                  : step.abs() == 1000
                  ? 3
                  : 2,
              child: TextButton(
                key: ValueKey('subtitleOffset$step'),
                style: TextButton.styleFrom(
                  minimumSize: const Size(0, 28),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  foregroundColor: step == 0 && delay == 0
                      ? StudioColors.textSecondary
                      : StudioColors.primaryBright,
                ),
                onPressed: () => _adjustSubtitleOffset(step),
                child: Tooltip(
                  message: switch (step) {
                    -1000 => '提前 1 秒',
                    -100 => '提前 0.1 秒 (Z)',
                    100 => '延后 0.1 秒 (X)',
                    1000 => '延后 1 秒',
                    _ => '重置偏移 (C)',
                  },
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      switch (step) {
                        -1000 => '提前 −1',
                        -100 => '−0.1',
                        100 => '+0.1',
                        1000 => '+1 延后',
                        _ =>
                          delay == 0
                              ? '0.0 秒'
                              : '${delay > 0 ? '+' : ''}${(delay / 1000).toStringAsFixed(1)} ↺',
                      },
                      style: const TextStyle(
                        fontSize: 12,
                        fontFeatures: StudioTypography.tabularFigures,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 悬停只更新这一句。操作区保留固定宽度，指针经过时台词不重新换行。
class _TranscriptLine extends StatefulWidget {
  const _TranscriptLine({
    super.key,
    required this.anchor,
    required this.segment,
    required this.order,
    required this.index,
    required this.time,
    required this.detail,
    required this.active,
    required this.selected,
    required this.query,
    required this.looping,
    required this.onJump,
    required this.onLoop,
    required this.onRetranslate,
  });

  final Key? anchor;
  final Segment segment;
  final SubtitleBilingualOrder order;
  final int index;
  final String time;
  final String detail;
  final bool active;
  final bool selected;
  final String query;
  final bool looping;
  final VoidCallback onJump;
  final VoidCallback onLoop;
  final VoidCallback? onRetranslate;

  @override
  State<_TranscriptLine> createState() => _TranscriptLineState();
}

class _TranscriptLineState extends State<_TranscriptLine> {
  bool _hover = false;
  bool _focused = false;

  Future<void> _copy() async {
    final text = subtitleTextForSegment(
      widget.segment,
      VideoSubtitleDisplayMode.bilingual,
      order: widget.order,
    );
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('已复制本句字幕'),
          duration: Duration(milliseconds: 800),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Widget _line(String text, {required TextStyle style}) {
    if (widget.query.isEmpty) return Text(text, style: style);
    final matches = RegExp(
      RegExp.escape(widget.query),
      caseSensitive: false,
    ).allMatches(text);
    final spans = <TextSpan>[];
    var offset = 0;
    for (final m in matches) {
      spans.add(TextSpan(text: text.substring(offset, m.start)));
      spans.add(
        TextSpan(
          text: text.substring(m.start, m.end),
          style: TextStyle(
            color: StudioColors.textPrimary,
            backgroundColor: StudioColors.primary.withValues(alpha: .30),
            fontWeight: FontWeight.w600,
          ),
        ),
      );
      offset = m.end;
    }
    spans.add(TextSpan(text: text.substring(offset)));
    return Text.rich(TextSpan(children: spans), style: style);
  }

  @override
  Widget build(BuildContext context) {
    final segment = widget.segment;
    final translation = segment.translation?.trim() ?? '';
    final translatedFirst =
        segment.text.isEmpty ||
        translation.isNotEmpty &&
            widget.order == SubtitleBilingualOrder.translationFirst;
    final index = widget.index;
    final active = widget.active || widget.looping;
    final loopLabel = widget.looping ? '停止单句循环' : '循环本句';
    final showTools = _hover || _focused;
    final hasPair = translation.isNotEmpty && segment.text.isNotEmpty;
    final ink = StudioColors.textPrimary;
    final secondary = StudioColors.textSecondary;
    final accent = StudioColors.primaryBright;
    return Semantics(
      key: ValueKey('readerCueState$index'),
      selected: widget.active,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: Focus(
          canRequestFocus: false,
          onFocusChange: (value) => setState(() => _focused = value),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: active
                  ? StudioColors.primary.withValues(alpha: .14)
                  : showTools
                  ? ink.withValues(alpha: .06)
                  : Colors.transparent,
              border: Border.all(
                color: widget.selected && !active
                    ? accent.withValues(alpha: .48)
                    : Colors.transparent,
                width: .7,
              ),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Stack(
              alignment: Alignment.centerLeft,
              children: [
                Positioned(
                  left: 2,
                  top: 10,
                  bottom: 10,
                  child: Container(
                    key: widget.anchor,
                    width: 3,
                    decoration: BoxDecoration(
                      color: active ? accent : Colors.transparent,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                InkWell(
                  key: ValueKey('transcriptRow$index'),
                  onTap: widget.onJump,
                  onDoubleTap: widget.onLoop,
                  hoverColor: Colors.transparent,
                  borderRadius: BorderRadius.circular(8),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(10, 8, 8, 8),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Opacity(
                          opacity: !hasPair && (showTools || active) ? 0 : 1,
                          child: Tooltip(
                            message: widget.detail,
                            child: SizedBox(
                              width: widget.time.length > 5 ? 64 : 47,
                              child: Text(
                                widget.time,
                                maxLines: 1,
                                style: TextStyle(
                                  fontFeatures: StudioTypography.tabularFigures,
                                  fontSize: 11.5,
                                  height: 1.62,
                                  color: active ? accent : secondary,
                                ),
                              ),
                            ),
                          ),
                        ),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _line(
                                translatedFirst ? translation : segment.text,
                                style: TextStyle(
                                  fontSize: 14,
                                  height: 1.38,
                                  fontStyle: segment.isFinal
                                      ? FontStyle.normal
                                      : FontStyle.italic,
                                  fontWeight: active
                                      ? FontWeight.w600
                                      : FontWeight.w400,
                                  color: !segment.isFinal
                                      ? secondary
                                      : active
                                      ? ink
                                      : ink.withValues(alpha: .90),
                                ),
                              ),
                              if (hasPair) ...[
                                const SizedBox(height: 3),
                                _line(
                                  translatedFirst ? segment.text : translation,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    height: 1.36,
                                    color: active
                                        ? ink.withValues(alpha: .82)
                                        : secondary,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                // 工具与时间码共用一列，悬停时不改变文字宽度与命中位置。
                Positioned(
                  left: 5,
                  top: hasPair ? 27 : 5,
                  child: Row(
                    children: [
                      Visibility(
                        visible: active || showTools,
                        maintainSize: true,
                        maintainAnimation: true,
                        maintainState: true,
                        child: SizedBox.square(
                          dimension: 24,
                          child: IconButton(
                            key: ValueKey('sentenceLoop$index'),
                            tooltip: loopLabel,
                            icon: Icon(
                              Icons.repeat_one_rounded,
                              size: 17,
                              semanticLabel: loopLabel,
                              color: widget.looping ? accent : secondary,
                            ),
                            padding: EdgeInsets.zero,
                            onPressed: widget.onLoop,
                          ),
                        ),
                      ),
                      Opacity(
                        opacity: showTools ? 1 : 0,
                        alwaysIncludeSemantics: true,
                        child: PopupMenuButton<VoidCallback>(
                          key: ValueKey('sentenceActions$index'),
                          tooltip: '更多单句操作',
                          padding: EdgeInsets.zero,
                          onSelected: (action) => action(),
                          itemBuilder: (_) => [
                            _readerAction(
                              'copySentence$index',
                              CupertinoIcons.doc_on_doc,
                              '复制本句',
                              _copy,
                            ),
                            _readerAction(
                              'repeatSentence$index',
                              Icons.repeat_one_rounded,
                              loopLabel,
                              widget.onLoop,
                            ),
                            if (widget.onRetranslate != null)
                              _readerAction(
                                'translateSentence$index',
                                CupertinoIcons.arrow_clockwise,
                                '单句重新翻译',
                                widget.onRetranslate!,
                              ),
                          ],
                          child: SizedBox.square(
                            dimension: 26,
                            child: Icon(
                              CupertinoIcons.ellipsis,
                              size: 16,
                              semanticLabel: '更多单句操作',
                              color: secondary,
                            ),
                          ),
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
    );
  }
}
