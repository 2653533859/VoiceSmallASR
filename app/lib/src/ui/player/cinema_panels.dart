part of 'vimpo_player_view.dart';

enum _CinemaPanel { transcript, settings, playlist }

enum _QuickTab { video, audio, subtitles }

/// 影院浮窗与工作室检查器共用操作和退出逻辑。
extension _CinemaPanels on _VimpoPlayerViewState {
  Widget _panelTabs<T extends Object>(
    Map<T, String> tabs,
    T selected,
    ValueChanged<T> onSelect,
  ) {
    final ink = StudioColors.textPrimary;
    final dockLabel = _narrowReader
        ? Platform.isAndroid
              ? '收起全文'
              : '收起全文 (Esc)'
        : _dockReader
        ? '文稿浮在画面上'
        : '画面与文稿并排';
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 12, 10),
      child: Row(
        children: [
          Expanded(
            child: CupertinoSlidingSegmentedControl<T>(
              key: const Key('inspectorSegments'),
              groupValue: selected,
              padding: const EdgeInsets.all(2),
              backgroundColor: ink.withValues(alpha: .075),
              thumbColor: Theme.of(context).brightness == Brightness.dark
                  ? Color.alphaBlend(
                      ink.withValues(alpha: .23),
                      StudioColors.chromePanel,
                    )
                  : StudioColors.surface,
              onValueChanged: (tab) {
                if (tab != null) onSelect(tab);
              },
              children: {
                for (final tab in tabs.entries)
                  tab.key: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Text(
                      tab.value,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.25,
                        color: selected == tab.key
                            ? ink
                            : StudioColors.warmTextSecondary,
                        fontWeight: selected == tab.key
                            ? FontWeight.w600
                            : FontWeight.w400,
                      ),
                    ),
                  ),
              },
            ),
          ),
          if (_mode == VimpoPlayerMode.cinema) ...[
            if (_panel == _CinemaPanel.transcript &&
                (_narrowReader || !Platform.isAndroid)) ...[
              const SizedBox(width: 4),
              SizedBox.square(
                dimension: 26,
                child: IconButton(
                  key: Key(_narrowReader ? 'readerCollapse' : 'readerDock'),
                  tooltip: dockLabel,
                  padding: EdgeInsets.zero,
                  onPressed: _narrowReader
                      ? () => _setReaderExpanded(false)
                      : _toggleReaderDock,
                  icon: Icon(
                    _narrowReader
                        ? CupertinoIcons.chevron_down
                        : CupertinoIcons.sidebar_right,
                    size: 16,
                    semanticLabel: dockLabel,
                    color: !_narrowReader && _dockReader
                        ? StudioColors.primaryBright
                        : StudioColors.textSecondary,
                  ),
                ),
              ),
            ] else
              const SizedBox(width: 8),
            _closePanelButton(),
          ],
        ],
      ),
    );
  }

  Widget _closePanelButton() => SizedBox.square(
    dimension: Platform.isAndroid ? 40 : 26,
    child: IconButton(
      key: const Key('cinemaClosePanel'),
      tooltip: Platform.isAndroid ? '关闭面板' : '关闭面板 (Esc)',
      padding: EdgeInsets.zero,
      onPressed: _closePanel,
      icon: Icon(
        CupertinoIcons.xmark_circle_fill,
        size: 19,
        semanticLabel: Platform.isAndroid ? '关闭面板' : '关闭面板 (Esc)',
        color: StudioColors.textSecondary,
      ),
    ),
  );

  /// 窄窗只构建播放点附近的台词。间隙预告下一句，不把它标成正在播放。
  Widget _readerPreview(
    Segment? current, {
    required bool short,
    required double panelWidth,
    required double panelHeight,
  }) {
    final segments = _result?.segments ?? const <Segment>[];
    final muted = StudioColors.textSecondary;
    final ink = StudioColors.textPrimary;
    final accent = StudioColors.primaryBright;
    final busy = _isTranscribing || widget.session?.recognition != null;
    if (segments.isEmpty) {
      final hasClips =
          !_controller.isRemote &&
          (_clips.isNotEmpty || _clipMarker.hasFullRange);
      final compact = hasClips && panelWidth < 400;
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: Row(
          children: [
            const Spacer(),
            if (hasClips)
              TextButton(
                key: const Key('readerClips'),
                onPressed: () => _selectSidebarTab(VimpoSidebarTab.clips),
                style: TextButton.styleFrom(
                  foregroundColor: ink,
                  minimumSize: const Size(32, 28),
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                ),
                child: Text(compact ? '片段' : '精彩片段', semanticsLabel: '精彩片段'),
              ),
            if (_onImportSubtitle != null)
              TextButton.icon(
                key: const Key('readerImport'),
                style: TextButton.styleFrom(foregroundColor: ink),
                onPressed: _onImportSubtitle,
                icon: compact
                    ? null
                    : const Icon(CupertinoIcons.folder, size: 15),
                label: const Text('导入字幕'),
              ),
            if (busy || !_controller.isRemote && _onTranscribe != null) ...[
              const SizedBox(width: 8),
              FilledButton.icon(
                key: const Key('readerRecognize'),
                onPressed: busy
                    ? () => _setReaderExpanded(true)
                    : _startTranscription,
                icon: compact
                    ? null
                    : const Icon(CupertinoIcons.waveform, size: 15),
                label: Text(busy ? '识别中…' : '本机识别'),
              ),
            ] else if (_onImportSubtitle == null)
              Text(
                _controller.selectedEmbeddedSubtitleTrackId == null
                    ? '暂无可用字幕'
                    : '已启用内嵌字幕',
                style: TextStyle(color: muted),
              ),
            const Spacer(),
            _closePanelButton(),
          ],
        ),
      );
    }

    final next = current == null
        ? segments.indexWhere((s) => _cueTime(s.end) > _controller.position)
        : segments.indexOf(current);
    final index = next < 0 ? segments.length - 1 : next;
    Widget line(int i) {
      final segment = segments[i];
      final selected = identical(segment, current);
      final focus = i == index;
      final lines = subtitleLinesForSegment(
        segment,
        VideoSubtitleDisplayMode.bilingual,
        order: _effectiveSubtitleStyle.bilingualOrder,
      );
      final height = focus ? (short ? 34.0 : panelHeight - 100) : 26.0;
      Widget cueText(SubtitleLine line, bool primary) => Text(
        line.text,
        maxLines: focus ? null : 1,
        overflow: focus ? TextOverflow.visible : TextOverflow.ellipsis,
        style: TextStyle(
          height: 1.3,
          fontSize: primary ? 13 : 12,
          fontWeight: primary ? FontWeight.w600 : FontWeight.w400,
          color: primary ? ink : muted,
        ),
      );
      return Material(
        color: selected ? accent.withValues(alpha: .13) : Colors.transparent,
        borderRadius: BorderRadius.circular(7),
        child: InkWell(
          key: ValueKey('transcriptRow$i'),
          borderRadius: BorderRadius.circular(7),
          onTap: () => _jumpToSentence(segment),
          onDoubleTap: () => _jumpToSentence(segment, loop: true),
          child: Container(
            height: height,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              children: [
                Text(
                  formatVideoDuration(_cueTime(segment.start)),
                  style: TextStyle(
                    fontSize: 11,
                    color: selected ? accent : muted,
                    fontFeatures: StudioTypography.tabularFigures,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: focus
                      ? SingleChildScrollView(
                          key: ValueKey('cuePreview$i'),
                          primary: false,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              for (final (n, text) in lines.indexed)
                                if (short)
                                  SingleChildScrollView(
                                    primary: false,
                                    scrollDirection: Axis.horizontal,
                                    child: cueText(text, n == 0),
                                  )
                                else
                                  cueText(text, n == 0),
                            ],
                          ),
                        )
                      : lines.isEmpty
                      ? const SizedBox.shrink()
                      : cueText(lines.first, false),
                ),
                if (identical(_loopSentence, segment))
                  Icon(CupertinoIcons.repeat_1, size: 14, color: accent),
              ],
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Row(
            children: [
              if (short)
                Expanded(child: line(index))
              else ...[
                const SizedBox(width: 8),
                Text(
                  '文稿',
                  style: TextStyle(
                    color: ink,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '${index + 1} / ${segments.length}',
                  style: TextStyle(color: muted, fontSize: 11),
                ),
                const Spacer(),
              ],
              if (_canReadBilingual && (!short || panelWidth >= 378))
                if (panelWidth >= 440)
                  SizedBox(
                    width: 28 + MediaQuery.textScalerOf(context).scale(58),
                    child: _readingModeButton(),
                  )
                else
                  _readingModeButton(iconOnly: true),
              SizedBox.square(
                  dimension: 28,
                  child: IconButton(
                    key: const Key('readerTiming'),
                    tooltip: '字幕时间偏移',
                    iconSize: 15,
                    color: muted,
                    padding: EdgeInsets.zero,
                    onPressed: () => _setReaderExpanded(true, timing: true),
                    icon: const Icon(
                      CupertinoIcons.time,
                      semanticLabel: '字幕时间偏移',
                    ),
                  ),
                ),
              TextButton(
                key: const Key('readerExpand'),
                onPressed: () => _setReaderExpanded(true),
                style: TextButton.styleFrom(
                  minimumSize: const Size(0, 28),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  foregroundColor: accent,
                ),
                child: Text(
                  short ? '全文' : '展开全文',
                  style: const TextStyle(fontSize: 12),
                ),
              ),
              _closePanelButton(),
            ],
          ),
          if (!short) ...[
            if (index > 0) line(index - 1),
            line(index),
            if (index + 1 < segments.length) line(index + 1),
          ],
        ],
      ),
    );
  }

  Widget _transcriptPanel(Segment? current) => LayoutBuilder(
    builder: (context, box) {
      if (_lastTranscriptSize != box.biggest) {
        _lastTranscriptSize = box.biggest;
        _lastActive = null;
      }
      return _transcriptContent(current, compact: box.maxHeight < 240);
    },
  );

  Widget _transcriptContent(Segment? current, {required bool compact}) => Column(
    children: [
      _panelTabs(
        const {
          VimpoSidebarTab.transcript: '文稿',
          VimpoSidebarTab.clips: '精彩片段',
          VimpoSidebarTab.style: '字幕样式',
        },
        _activeTab,
        _selectSidebarTab,
      ),
      if (!compact && _controller.filePath != null &&
          (_controller.isLocalAudioOnly || _controller.usingPictureOverride))
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
          child: _buildPictureSourceBar(_controller),
        ),
      Expanded(
        child: switch (_activeTab) {
          VimpoSidebarTab.transcript => _buildTranscriptTabContent(
            current,
            compact: compact,
          ),
          VimpoSidebarTab.clips => _buildClipsTabContent(),
          VimpoSidebarTab.style => _buildStyleTabContent(),
        },
      ),
    ],
  );

  Widget _quickSettings() {
    final options = ListView(
      key: ValueKey(_quickTab),
      padding: const EdgeInsets.fromLTRB(18, 0, 18, 20),
      children: switch (_quickTab) {
        _QuickTab.video => _videoOptions(),
        _QuickTab.audio => _audioOptions(),
        _QuickTab.subtitles => _captionOptions(),
      },
    );
    return Column(
      children: [
        _panelTabs(
          const {
            _QuickTab.video: '视频',
            _QuickTab.audio: '音频',
            _QuickTab.subtitles: '字幕',
          },
          _quickTab,
          _selectQuickTab,
        ),
        // 与设置页一致，避免倍速或音量滑块的浮层脱离当前标签的读屏树。
        Expanded(
          child: Platform.isMacOS
              ? Overlay.wrap(
                  key: ValueKey(_quickTab),
                  clipBehavior: Clip.none,
                  child: options,
                )
              : options,
        ),
      ],
    );
  }

  Widget _heading(String text) => Padding(
    padding: const EdgeInsets.only(top: 20, bottom: 9),
    child: Text(
      text,
      style: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w600,
        color: StudioColors.textPrimary,
      ),
    ),
  );

  Widget _choices<T>(
    Map<T, String> choices,
    T? selected,
    ValueChanged<T> choose,
  ) {
    final mobile = Platform.isAndroid;
    Widget button(MapEntry<T, String> entry) {
      final active = entry.key == selected;
      final label = Text(
        entry.value,
        style: TextStyle(
          color: active ? StudioColors.onPrimary : StudioColors.textPrimary,
          fontSize: 12,
          fontWeight: FontWeight.w500,
        ),
      );
      return Semantics(
        button: true,
        selected: active,
        child: InkWell(
          onTap: () => choose(entry.key),
          borderRadius: BorderRadius.circular(5),
          child: Ink(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(5),
              color: active ? StudioColors.primary : null,
            ),
            child: Center(
              child: mobile
                  ? Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 3),
                      child: FittedBox(fit: BoxFit.scaleDown, child: label),
                    )
                  : label,
            ),
          ),
        ),
      );
    }

    return Container(
      height: mobile ? null : 29,
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: StudioColors.textPrimary.withValues(alpha: .09),
        borderRadius: BorderRadius.circular(7),
      ),
      child: mobile
          ? LayoutBuilder(
              builder: (context, box) {
                // 空间不足时分两行，避免倍速与画面比例挤在过窄的触摸区内。
                final count = choices.length;
                final minimum = MediaQuery.textScalerOf(context).scale(12) > 16
                    ? 68.0
                    : 48.0;
                final columns = box.maxWidth < minimum * count
                    ? (count / 2).ceil()
                    : count;
                // 让选中底色随列表一起滚动，不能画到固定页签后面。
                return Material(
                  type: MaterialType.transparency,
                  child: Wrap(
                    alignment: WrapAlignment.center,
                    children: [
                      for (final entry in choices.entries)
                        SizedBox(
                          width: box.maxWidth / columns,
                          height: 48,
                          child: button(entry),
                        ),
                    ],
                  ),
                );
              },
            )
          : Row(
              children: [
                for (final entry in choices.entries)
                  Expanded(child: button(entry)),
              ],
            ),
    );
  }

  Widget _panelAction(
    String label,
    IconData icon,
    VoidCallback? action, {
    String? detail,
    bool selected = false,
  }) => InkWell(
    borderRadius: BorderRadius.circular(6),
    onTap: action,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 9),
      child: Row(
        children: [
          Icon(
            selected ? CupertinoIcons.checkmark : icon,
            size: 16,
            color: selected
                ? StudioColors.primaryBright
                : StudioColors.textSecondary,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              label,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                color: action == null
                    ? StudioColors.textMuted
                    : StudioColors.textPrimary,
              ),
            ),
          ),
          if (detail != null)
            Text(
              detail,
              style: TextStyle(
                fontSize: 12,
                fontFeatures: StudioTypography.tabularFigures,
                color: StudioColors.textSecondary,
              ),
            ),
        ],
      ),
    ),
  );

  List<Widget> _videoOptions() {
    final video = _controller;
    final noPicture = video.isLocalAudioOnly && !video.usingPictureOverride;
    String marker(Duration? point) =>
        point == null ? '—' : formatClipTimestamp(point);
    return [
      if (!noPicture) ...[
        _heading('画面比例'),
        _choices<double?>(
          {null: '原始', 4 / 3: '4:3', 16 / 9: '16:9', 1: '1:1', 2.35: '2.35:1'},
          _aspectRatio,
          _setAspectRatio,
        ),
        _heading('画面适配'),
        _choices(
          const {
            BoxFit.contain: '完整显示',
            BoxFit.cover: '裁切填满',
            BoxFit.fill: '拉伸',
          },
          _videoFit,
          _setVideoFit,
        ),
        _heading('旋转'),
        _choices(
          const {0: '0°', 1: '90°', 2: '180°', 3: '270°'},
          _rotation,
          _setRotation,
        ),
      ],
      const SizedBox(height: 20),
      CinemaRatePicker(rate: video.rate, onRate: _setSpeed),
      const SizedBox(height: 8),
      if (video.duration > Duration.zero)
        _panelAction(
          '跳转至…',
          CupertinoIcons.time,
          _jumpToTime,
          detail: Platform.isAndroid ? null : '⌘J',
        ),
      if (!noPicture)
        Row(
          children: [
            Expanded(
              child: _panelAction(
                '上一帧',
                CupertinoIcons.backward_end_fill,
                () => video.stepFrames(-1),
                detail: Platform.isAndroid ? null : '[',
              ),
            ),
            const SizedBox(width: 24),
            Expanded(
              child: _panelAction(
                '下一帧',
                CupertinoIcons.forward_end_fill,
                () => video.stepFrames(1),
                detail: Platform.isAndroid ? null : ']',
              ),
            ),
          ],
        ),
      if (video.duration > Duration.zero) ...[
        _heading('A–B 循环'),
        _panelAction(
          '设为起点 A',
          CupertinoIcons.arrow_right_to_line,
          _setClipInPoint,
          detail: Platform.isAndroid
              ? marker(_clipMarker.markIn)
              : '${marker(_clipMarker.markIn)}   I',
        ),
        _panelAction(
          '设为终点 B',
          CupertinoIcons.arrow_left_to_line,
          _setClipOutPoint,
          detail: Platform.isAndroid
              ? marker(_clipMarker.markOut)
              : '${marker(_clipMarker.markOut)}   O',
        ),
        _panelAction(
          _selectionPlayback == _SelectionPlayback.loop ? '停止循环' : '循环选区',
          CupertinoIcons.repeat,
          _clipMarker.hasFullRange
              ? () => _playSelection(_SelectionPlayback.loop)
              : null,
          detail: Platform.isAndroid ? null : 'B',
        ),
        if (_clipMarker.markIn != null || _clipMarker.markOut != null)
          _panelAction('清除标记', CupertinoIcons.xmark, _clipMarker.clear),
      ],
    ];
  }

  List<Widget> _audioOptions() => [
    _heading('音量'),
    Row(
      children: [
        IconButton(
          tooltip:
              '${_controller.muted ? '取消静音' : '静音'}${Platform.isAndroid ? '' : ' (M)'}',
          onPressed: _toggleMute,
          icon: Icon(
            _controller.muted
                ? CupertinoIcons.speaker_slash_fill
                : CupertinoIcons.speaker_2_fill,
            size: 18,
          ),
        ),
        Expanded(
          child: Slider(
            max: 100,
            value: _controller.volume,
            onChanged: _changeVolume,
          ),
        ),
        Text(
          '${_controller.volume.round()}%',
          style: TextStyle(
            fontFeatures: StudioTypography.tabularFigures,
            color: StudioColors.textPrimary,
          ),
        ),
      ],
    ),
    _heading('音轨'),
    if (_controller.audioTracks.isEmpty)
      Text(
        '当前媒体没有可选择的音轨',
        style: TextStyle(color: StudioColors.textSecondary, fontSize: 12),
      )
    else ...[
      _panelAction(
        '自动选择',
        CupertinoIcons.music_note,
        () => _controller.selectAudioTrack(null),
        selected: _controller.audioTrackId == null,
        detail:
            _controller.audioTrackId == null && _recognitionTrackName != null
            ? '音轨 ${_controller.audioStream!.index + 1}'
            : null,
      ),
      for (final track in _controller.audioTracks.entries)
        _panelAction(
          track.value,
          CupertinoIcons.music_note,
          () => _controller.selectAudioTrack(track.key),
          selected: _controller.audioTrackId == track.key,
        ),
      if (_recognitionTrackName != null) _heading('本机识别跟随音轨，字幕分轨缓存'),
    ],
  ];

  void _recognizeSelection() {
    final start = _clipMarker.markIn ?? _controller.position;
    widget.session?.onRecognizeRange?.call(
      start,
      _clipMarker.hasFullRange ? _clipMarker.markOut : null,
    );
  }

  Widget _recognitionStatus({bool compact = false}) {
    final session = widget.session!;
    final task = session.recognition;
    final error = session.recognitionError;
    final value = task?.progress;
    final percent = value == null ? '' : ' ${(value * 100).round()}%';
    final title = error != null
        ? '本地识别未完成'
        : task!.cancelled
        ? '正在取消'
        : task.saving
        ? '保存字幕'
        : '本地识别$percent · ${task.completedLines} 句';
    final detail = error ?? task!.status;
    final destination = task?.hasOriginal == true
        ? '保留原文件'
        : session.itemDirectory == null
        ? '完成后缓存到本机'
        : '完成后写入影视库';
    final source = '《${session.videoTitle}》';
    return Container(
      key: const Key('playerRecognitionStatus'),
      padding: EdgeInsets.fromLTRB(12, compact ? 0 : 3, 10, compact ? 2 : 9),
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: StudioColors.glassBorder, width: .6),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                error == null
                    ? CupertinoIcons.waveform
                    : CupertinoIcons.exclamationmark_circle,
                size: 14,
                color: error == null
                    ? StudioColors.primaryBright
                    : StudioColors.error,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Tooltip(
                  message: '$source\n$detail',
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: StudioColors.textPrimary,
                      fontFeatures: StudioTypography.tabularFigures,
                    ),
                  ),
                ),
              ),
              TextButton(
                key: Key(
                  error == null
                      ? 'cancelPlayerRecognition'
                      : 'retryPlayerRecognition',
                ),
                onPressed: error == null
                    ? session.onCancelRecognition
                    : _startTranscription,
                style: TextButton.styleFrom(
                  minimumSize: const Size(42, 27),
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  foregroundColor: StudioColors.primaryBright,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  textStyle: const TextStyle(fontSize: 12),
                ),
                child: Text(error == null ? '取消识别' : '重试识别'),
              ),
            ],
          ),
          if (error == null)
            LinearProgressIndicator(
              key: const Key('playerRecognitionProgress'),
              value: value,
              semanticsLabel: '本地字幕识别进度',
              minHeight: 3,
              borderRadius: BorderRadius.circular(2),
              color: StudioColors.primaryBright,
              backgroundColor: StudioColors.chromeFill,
            ),
          if (!compact) ...[
            const SizedBox(height: 6),
            if (task != null && !task.cancelled)
              Text(
                '$destination · $source',
                key: const Key('recognitionDestination'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: StudioColors.textSecondary, fontSize: 11.5),
              ),
            Text(
              detail,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: StudioColors.textSecondary,
                fontSize: 11.5,
                fontFeatures: StudioTypography.tabularFigures,
              ),
            ),
          ],
        ],
      ),
    );
  }

  List<Widget> _captionOptions() => [
    if (_controller.noAudio)
      _heading('影片没有音轨，可以导入字幕文件')
    else if (_recognitionTrackName case final name?)
      _heading('识别音源 · $name'),
    if (widget.session?.subtitleIssue case final issue?) ...[
      _heading(issue),
      if (_onImportSubtitle != null)
        _panelAction('重新定位或导入字幕…', CupertinoIcons.folder, _onImportSubtitle),
    ] else if (widget.session?.subtitleSource case final source?)
      _heading('已载入 · $source · ${_result?.length ?? 0} 句'),
    if (widget.session?.onRestoreSubtitleDraft case final restore?)
      _panelAction('恢复本片字幕草稿…', CupertinoIcons.arrow_counterclockwise, restore),
    if (_subtitleModes.length > 1) ...[
      _heading(
        _subtitleModes.contains(VideoSubtitleDisplayMode.bilingual)
            ? '字幕显示 · 已有双语'
            : _subtitleModes.contains(VideoSubtitleDisplayMode.original)
            ? '字幕显示 · 已有原文'
            : '字幕显示 · 已有译文',
      ),
      _choices(
        {
          VideoSubtitleDisplayMode.off: '关闭',
          if (_subtitleModes.contains(VideoSubtitleDisplayMode.original))
            VideoSubtitleDisplayMode.original: '原文',
          if (_subtitleModes.contains(VideoSubtitleDisplayMode.translation))
            VideoSubtitleDisplayMode.translation: '译文',
          if (_subtitleModes.contains(VideoSubtitleDisplayMode.bilingual))
            VideoSubtitleDisplayMode.bilingual: '双语',
        },
        _controller.selectedEmbeddedSubtitleTrackId == null
            ? _documentMode
            : null,
        _setSubtitleMode,
      ),
      if (_onTranslate != null &&
          !_isTranscribing &&
          !_subtitleModes.contains(VideoSubtitleDisplayMode.translation))
        _panelAction(
          _chooseTargetFirst ? '选择译文语言…' : '翻译为$_targetLanguage',
          CupertinoIcons.globe,
          _chooseTargetFirst ? widget.session?.onChooseTranslationLanguage : _onTranslate,
        ),
    ] else
      _heading(_isTranscribing
          ? '正在处理字幕'
          : _controller.embeddedSubtitleTracks.isEmpty
          ? '暂无字幕'
          : '识别或导入字幕'),
    const SizedBox(height: 10),
    if (widget.session?.recognition != null ||
        widget.session?.recognitionError != null)
      _recognitionStatus()
    else if (_subtitleModes.length == 1 &&
        _onTranscribe != null &&
        !_isTranscribing)
      FilledButton.icon(
        onPressed: _startTranscription,
        icon: const Icon(CupertinoIcons.waveform, size: 16),
        label: Text(widget.modelReady ? '开始识别字幕' : '准备识别模型…'),
        style: FilledButton.styleFrom(
          backgroundColor: StudioColors.primary,
          foregroundColor: StudioColors.onPrimary,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
      )
    else if (_onTranscribe != null || _isTranscribing)
      _panelAction(
        _isTranscribing ? '查看识别进度' : '重新识别整部影片…',
        CupertinoIcons.waveform,
        _isTranscribing
            ? () => _selectSidebarTab(VimpoSidebarTab.transcript)
            : _startTranscription,
      ),
    if (widget.session?.onDiagnostics case final details?)
      Semantics(
        button: true,
        child: _panelAction('识别详情…', CupertinoIcons.chart_bar, details),
      ),
    if (widget.session?.onRecognizeRange != null && widget.modelReady)
      _panelAction(
        '识别选区…',
        CupertinoIcons.selection_pin_in_out,
        _recognizeSelection,
        detail: _clipMarker.hasFullRange ? '已标记 I / O' : '从当前位置',
      ),
    if (_onImportSubtitle != null && widget.session?.subtitleIssue == null)
      _panelAction('导入字幕文件…', CupertinoIcons.folder, _onImportSubtitle),
    if (widget.onModelSettings != null)
      _panelAction(
        '识别模型…',
        Icons.memory_rounded,
        widget.onModelSettings,
        detail: widget.modelProgressLabel ?? widget.modelStatus ??
            (widget.modelReady ? '已就绪' : '未就绪'),
      ),
    if (_controller.embeddedSubtitleTracks.isNotEmpty) ...[
      _heading('内嵌字幕'),
      _panelAction(
        '关闭内嵌字幕',
        CupertinoIcons.captions_bubble,
        () => _setSubtitleMode(_subtitleDisplayMode),
        selected: _controller.selectedEmbeddedSubtitleTrackId == null,
      ),
      for (final track in _controller.embeddedSubtitleTracks)
        _panelAction(
          [
            track.title ?? '字幕轨 ${track.id}',
            subtitleLanguageName(track.language),
          ].join(' · '),
          CupertinoIcons.captions_bubble,
          () => _useEmbeddedCaption(track.id),
          selected: _controller.selectedEmbeddedSubtitleTrackId == track.id,
        ),
    ],
    if (_subtitleModes.length > 1) ...[
      _heading(
        _result?.unalignedTranslationCount != null
            ? _result!.subtitleCount
            : '文稿  $_currentLanguages',
      ),
      _panelAction(
        '字幕文稿',
        CupertinoIcons.text_alignleft,
        () => _selectSidebarTab(VimpoSidebarTab.transcript),
        detail: _result?.unalignedTranslationCount == null
            ? _result?.subtitleCount
            : '时间码未对齐',
      ),
    ],
    _panelAction(
      '字幕样式',
      CupertinoIcons.textformat_size,
      () => _selectSidebarTab(VimpoSidebarTab.style),
    ),
    if ((_result?.length ?? 0) > 0) ...[
      _heading('字幕偏移   $_offsetLabel'),
      _timingControls(),
    ],
  ];

  Widget _playlistPanel() {
    // 等实际列表挂载后再居中。迷你窗口发出展开请求的那一帧可能还没有列表。
    if (!_queueScroll.hasClients) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_queueScroll.hasClients) return;
        final position = _queueScroll.position;
        final offset =
            48.0 * _playlistIndex - (position.viewportDimension - 48) / 2;
        _queueScroll.jumpTo(offset.clamp(0.0, position.maxScrollExtent));
      });
    }
    final items = widget.playlist;
    final selected = _playlistIndex;
    final edit = widget.onPlaylistChanged;
    final canEdit = edit != null && !_controller.busy && items.length > 1;
    final next = selected >= 0 && selected + 1 < items.length;
    final autoplay = widget.queueAutoplay;
    final muted = StudioColors.textSecondary;

    void reorder(int from, int to) {
      if (!canEdit || from == to) return;
      final order = [...items];
      final moved = order.removeAt(from);
      order.insert(to, moved);
      edit(order);
    }

    return Column(
      children: [
        SizedBox(
          height: 48,
          child: Row(
            children: [
              const SizedBox(width: 16),
              Text(
                '播放列表',
                style: TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 14,
                  color: StudioColors.textPrimary,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  '${items.length} 项',
                  style: TextStyle(fontSize: 12, color: muted),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (widget.onAppendMedia != null)
                IconButton(
                  key: const Key('playlistAppend'),
                  tooltip: '追加到播放列表',
                  icon: const Icon(
                    CupertinoIcons.plus,
                    size: 16,
                    semanticLabel: '追加到播放列表',
                  ),
                  onPressed: widget.onAppendMedia,
                ),
              if (canEdit && selected >= 0)
                PopupMenuButton<String>(
                  key: const Key('playlistMore'),
                  tooltip: '列表选项',
                  icon: const Icon(
                    CupertinoIcons.ellipsis_circle,
                    size: 18,
                    semanticLabel: '列表选项',
                  ),
                  onSelected: (value) {
                    if (value == 'current') edit([items[selected]]);
                    if (value == 'remove') edit([...items]..removeAt(selected));
                  },
                  itemBuilder: (_) => [
                    const PopupMenuItem(
                      value: 'current',
                      child: Text('仅保留当前项'),
                    ),
                    PopupMenuItem(
                      value: 'remove',
                      child: Text(next ? '移除当前项并播放下一项' : '移除当前项并播放上一项'),
                    ),
                  ],
                ),
              _closePanelButton(),
            ],
          ),
        ),
        Divider(height: 1, color: StudioColors.glassBorder),
        Expanded(
          child: ReorderableListView.builder(
            key: const Key('playlistItems'),
            scrollController: _queueScroll,
            padding: EdgeInsets.zero,
            buildDefaultDragHandles: false,
            onReorderItem: reorder,
            itemCount: items.length,
            itemExtent: 48,
            proxyDecorator: (child, _, animation) => Material(
              color: StudioColors.chromePanel,
              borderRadius: BorderRadius.circular(10),
              clipBehavior: Clip.antiAlias,
              elevation: 6,
              child: child,
            ),
            itemBuilder: (_, index) {
              final item = items[index];
              final active = index == selected;
              final ink = active ? StudioColors.primaryBright : muted;
              final ext = p.extension(item.mediaPath);
              final detail = active && _controller.duration > Duration.zero
                  ? formatVideoDuration(_controller.duration)
                  : item.duration > Duration.zero
                  ? item.formattedDuration
                  : isNetworkMediaSource(item.mediaPath)
                  ? '网络'
                  : ext.length > 1 && ext.length <= 6
                  ? ext.substring(1).toUpperCase()
                  : '';
              return Padding(
                key: ValueKey(item.watchKey),
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                child: Material(
                  borderRadius: BorderRadius.circular(9),
                  clipBehavior: Clip.antiAlias,
                  color: active
                      ? StudioColors.primaryFocus
                      : Colors.transparent,
                  child: Row(
                    children: [
                      if (canEdit)
                        ReorderableDragStartListener(
                          key: ValueKey('playlistDrag$index'),
                          index: index,
                          child: MouseRegion(
                            cursor: SystemMouseCursors.grab,
                            child: Tooltip(
                              message: '拖动排序',
                              child: SizedBox(
                                width: 28,
                                height: 42,
                                child: Icon(
                                  CupertinoIcons.line_horizontal_3,
                                  semanticLabel: '拖动排序 · ${item.title}',
                                  size: 14,
                                  color: muted.withValues(alpha: .65),
                                ),
                              ),
                            ),
                          ),
                        )
                      else
                        const SizedBox(width: 10),
                      Expanded(
                        child: InkWell(
                          key: ValueKey('playlistRow$index'),
                          onTap: () => _openPlaylistIndex(index),
                          child: Row(
                            children: [
                              SizedBox(
                                width: 24,
                                child: active
                                    ? Icon(
                                        _controller.playing
                                            ? CupertinoIcons.speaker_2_fill
                                            : CupertinoIcons.pause_fill,
                                        color: ink,
                                        size: 14,
                                      )
                                    : Text(
                                        '${index + 1}',
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: muted,
                                        ),
                                      ),
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  item.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontWeight: active
                                        ? FontWeight.w600
                                        : FontWeight.w400,
                                    fontSize: 13,
                                    color: StudioColors.textPrimary,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                detail,
                                style: TextStyle(
                                  fontFeatures: StudioTypography.tabularFigures,
                                  fontSize: 11,
                                  color: ink,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (canEdit && !active)
                        IconButton(
                          key: ValueKey('playlistRemove$index'),
                          tooltip: '从播放列表移除',
                          onPressed: () => edit([...items]..removeAt(index)),
                          constraints: const BoxConstraints.tightFor(
                            width: 31,
                            height: 32,
                          ),
                          padding: EdgeInsets.zero,
                          icon: Icon(
                            CupertinoIcons.xmark,
                            semanticLabel: '从播放列表移除 · ${item.title}',
                            size: 11,
                            color: muted,
                          ),
                        )
                      else
                        const SizedBox(width: 31),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        if (items.length > 1) ...[
          Divider(height: 1, color: StudioColors.glassBorder),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 4, 6, 4),
            child: Row(
              children: [
                if (widget.onQueueAutoplayChanged != null) ...[
                  Expanded(
                    child: MergeSemantics(
                      child: Tooltip(
                        message: '按列表顺序播放，到最后一项停止',
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () =>
                              widget.onQueueAutoplayChanged!(!autoplay),
                          child: Row(
                            children: [
                              Transform.scale(
                                scale: .73,
                                child: CupertinoSwitch(
                                  key: const Key('playlistAutoplay'),
                                  value: autoplay,
                                  activeTrackColor: StudioColors.primary,
                                  onChanged: widget.onQueueAutoplayChanged,
                                ),
                              ),
                              Expanded(
                                child: Text(
                                  autoplay
                                      ? (next ? '连续播放 · 队尾停止' : '已到队尾 · 播完停止')
                                      : '连续播放',
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 12, color: muted),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ] else
                  const Spacer(),
                if (!_mini)
                  IconButton(
                    tooltip: Platform.isAndroid ? '上一项' : '上一项 (⌘←)',
                    onPressed: selected > 0
                        ? () => _openPlaylistIndex(selected - 1)
                        : null,
                    icon: Icon(
                      CupertinoIcons.backward_end_fill,
                      size: 16,
                      semanticLabel: Platform.isAndroid ? '上一项' : '上一项 (⌘←)',
                    ),
                  ),
                if (!_mini)
                  IconButton(
                    tooltip: Platform.isAndroid ? '下一项' : '下一项 (⌘→)',
                    onPressed: next
                        ? () => _openPlaylistIndex(selected + 1)
                        : null,
                    icon: Icon(
                      CupertinoIcons.forward_end_fill,
                      size: 16,
                      semanticLabel: Platform.isAndroid ? '下一项' : '下一项 (⌘→)',
                    ),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}
