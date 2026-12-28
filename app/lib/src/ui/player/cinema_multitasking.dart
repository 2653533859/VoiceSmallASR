part of 'vimpo_player_view.dart';

/// 迷你模式沿用当前的波形、队列和播放时钟。还原时不用重新打开文件。
extension _CinemaMultitasking on _VimpoPlayerViewState {
  Widget _audioBackdrop({
    required Rect area,
    required double captionHeight,
    required SubtitlePosition position,
  }) {
    // 与屏幕字幕共用可用区域。留出当前句及点击空间，空白处仍能轻点播放或暂停。
    final room = math.max(0.0, area.height - captionHeight);
    final lane = captionHeight > 0 && position == SubtitlePosition.center
        ? room / 2
        : room;
    final start =
        area.top + (position == SubtitlePosition.top ? captionHeight : 0);
    final height = math.min(152.0, math.max(0.0, lane - 16));
    final inset = (area.width * .055).clamp(14.0, 52.0);
    final video = _controller;
    return DecoratedBox(
      key: const Key('audioBackdrop'),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xff20242b), Color(0xff101115)],
        ),
      ),
      child: Stack(
        children: [
          if (height >= 14 && area.width > inset * 2 + 1)
            Positioned(
              left: inset,
              top: start + (lane - height) / 2,
              width: area.width - inset * 2,
              height: height,
              child: MouseRegion(
                cursor: SystemMouseCursors.click,
                child: AudioWaveform(
                  compact: true,
                  peaks: _peaks,
                  position: video.position,
                  duration: video.duration,
                  loading: _peaksLoading,
                  onSeek: video.seek,
                  hint: height >= 54 ? _waveformHint() : null,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildMiniPlayer() {
    final video = _controller;
    final ink = StudioColors.textPrimary;
    final muted = StudioColors.textSecondary;
    final active = _playlistIndex;
    final single = widget.playlist.length <= 1;
    final playlist = _panel == _CinemaPanel.playlist;
    final playLabel = video.playing ? '暂停 (空格)' : '播放 (空格)';
    final title = _videoTitle.isEmpty
        ? p.basename(video.filePath ?? '')
        : _videoTitle;

    Widget button(
      String id,
      String tip,
      IconData icon,
      VoidCallback? action, {
      bool selected = false,
      double size = 16,
    }) {
      return SizedBox.square(
        dimension: 32,
        child: IconButton(
          key: Key(id),
          tooltip: tip,
          padding: EdgeInsets.zero,
          iconSize: size,
          color: selected ? StudioColors.primaryBright : ink,
          onPressed: action,
          icon: Icon(icon, semanticLabel: tip),
        ),
      );
    }

    Widget time(Duration value) => SizedBox(
      width: 51,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          formatVideoDuration(value),
          style: TextStyle(
            color: muted,
            fontSize: 11,
            fontFeatures: StudioTypography.tabularFigures,
          ),
        ),
      ),
    );

    final controls = SizedBox(
      height: 132,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          GestureDetector(
            key: const Key('miniTitle'),
            behavior: HitTestBehavior.opaque,
            onDoubleTap: () => _setMini(false),
            onPanStart: (_) => unawaited(
              _VimpoPlayerViewState._window.invokeMethod<void>('dragWindow'),
            ),
            child: Padding(
              padding: const EdgeInsets.only(left: 80, right: 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: ink,
                      ),
                    ),
                  ),
                  button(
                    'miniPin',
                    _miniPinned ? '取消迷你窗口置顶' : '迷你窗口置顶',
                    _miniPinned ? CupertinoIcons.pin_fill : CupertinoIcons.pin,
                    _togglePin,
                    selected: _miniPinned,
                    size: 15,
                  ),
                  button(
                    'miniReturn',
                    '还原播放器 (Esc)',
                    CupertinoIcons.arrow_up_left_arrow_down_right,
                    () => _setMini(false),
                    size: 14,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 4),
          SizedBox(
            height: 30,
            child: Row(
              children: [
                const SizedBox(width: 5),
                time(video.position),
                Expanded(
                  child: CinemaControls.progressSemantics(
                    video: video,
                    onSeekBy: _seekBy,
                    child: AudioWaveform(
                      key: const Key('miniWaveform'),
                      compact: true,
                      peaks: _peaks,
                      loading: _peaksLoading,
                      duration: video.duration,
                      position: video.position,
                      onSeek: video.seek,
                    ),
                  ),
                ),
                time(video.duration),
                const SizedBox(width: 5),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                button(
                  'miniMute',
                  video.muted ? '取消静音 (M)' : '静音 (M)',
                  video.muted
                      ? CupertinoIcons.speaker_slash_fill
                      : CupertinoIcons.speaker_2_fill,
                  _toggleMute,
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (single)
                      button(
                        'miniRewind',
                        '后退 10 秒 (J)',
                        CupertinoIcons.gobackward_10,
                        () => _seekBy(-10),
                      )
                    else
                      button(
                        'miniPrevious',
                        '上一项 (⌘←)',
                        CupertinoIcons.backward_end_fill,
                        active > 0
                            ? () => _openPlaylistIndex(active - 1)
                            : null,
                      ),
                    const SizedBox(width: 12),
                    SizedBox.square(
                      dimension: 38,
                      child: IconButton.filled(
                        key: const Key('miniPlayPause'),
                        tooltip: playLabel,
                        onPressed: video.busy ? null : _playPause,
                        style: IconButton.styleFrom(
                          backgroundColor: ink,
                          foregroundColor: StudioColors.chromePanel,
                        ),
                        icon: Icon(
                          video.playing
                              ? CupertinoIcons.pause_fill
                              : CupertinoIcons.play_fill,
                          semanticLabel: playLabel,
                          size: 19,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    if (single)
                      button(
                        'miniForward',
                        '前进 10 秒 (L)',
                        CupertinoIcons.goforward_10,
                        () => _seekBy(10),
                      )
                    else
                      button(
                        'miniNext',
                        '下一项 (⌘→)',
                        CupertinoIcons.forward_end_fill,
                        active >= 0 && active + 1 < widget.playlist.length
                            ? () => _openPlaylistIndex(active + 1)
                            : null,
                      ),
                  ],
                ),
                button(
                  'miniPlaylist',
                  playlist ? '收起播放列表 (P)' : '展开播放列表 (P)',
                  CupertinoIcons.list_bullet,
                  _hasPlaylist
                      ? () => _togglePanel(_CinemaPanel.playlist)
                      : null,
                  selected: playlist,
                ),
              ],
            ),
          ),
        ],
      ),
    );
    return Material(
      key: const Key('audioMiniPlayer'),
      color: StudioColors.chromePanel,
      child: LayoutBuilder(
        builder: (_, box) {
          // AppKit 改变窗口和 Flutter 收到新尺寸之间可能相差一帧。
          if (!playlist || box.maxHeight < (single ? 230 : 252)) {
            return controls;
          }
          return Column(
            children: [
              controls,
              Divider(height: 1, color: StudioColors.glassBorder),
              Expanded(child: _playlistPanel()),
            ],
          );
        },
      ),
    );
  }
}
