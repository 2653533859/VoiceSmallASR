import 'dart:ui' show ImageFilter;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:vsasr_app/src/ui/theme/studio_theme.dart';
import 'package:vsasr_app/src/video/video_playback_controller.dart';
import 'package:vsasr_app/src/video/video_player_widgets.dart';

/// 仅裁切毛玻璃背景，进度条的缩略图需要越过控制条边缘。
class CinemaMaterial extends StatelessWidget {
  const CinemaMaterial({
    super.key,
    required this.child,
    this.radius = 14,
    this.tint = const Color(0xC5262629),
    this.gradient,
  });

  final Widget child;
  final double radius;
  final Color tint;
  final Gradient? gradient;

  @override
  Widget build(BuildContext context) {
    final border = BorderRadius.circular(radius);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: border,
        boxShadow: const [
          BoxShadow(
            color: Colors.black38,
            blurRadius: 22,
            offset: Offset(0, 5),
          ),
        ],
      ),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: ClipRRect(
              borderRadius: border,
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: gradient == null ? tint : null,
                    gradient: gradient,
                    borderRadius: border,
                    border: radius == 0
                        ? const Border(left: BorderSide(color: Colors.white12))
                        : Border.all(
                            color: const Color(0x38FFFFFF),
                            width: 0.7,
                          ),
                  ),
                ),
              ),
            ),
          ),
          Semantics(
            container: true,
            explicitChildNodes: true,
            child: Material(type: MaterialType.transparency, child: child),
          ),
        ],
      ),
    );
  }
}

const cinemaRates = <double>[0.5, 0.75, 1, 1.25, 1.5, 2];

String cinemaRateLabel(double rate) =>
    '${rate == rate.roundToDouble() ? rate.toInt() : rate}×';

/// 归一化坐标保留手动摆放的位置。窗口、侧栏尺寸变化后仍能拖到整条控制栏。
class CinemaControls extends StatefulWidget {
  const CinemaControls({
    super.key,
    required this.video,
    required this.scrubber,
    this.mobile = false,
    required this.onMove,
    required this.onReset,
    required this.onSeekBy,
    required this.onPlayPause,
    required this.onMute,
    required this.onVolume,
    required this.onRate,
    required this.onJump,
    required this.onCaptions,
    required this.captionLabel,
    required this.onQuickSettings,
    required this.onPlaylist,
    required this.onFullscreen,
    required this.fullscreen,
  });

  final VideoPlaybackController video;
  final Widget scrubber;
  final bool mobile;
  final ValueChanged<Offset> onMove;
  final VoidCallback onReset;
  final ValueChanged<int> onSeekBy;
  final VoidCallback onPlayPause;
  final VoidCallback onMute;
  final ValueChanged<double> onVolume;
  final ValueChanged<double> onRate;
  final VoidCallback onJump;
  final VoidCallback onCaptions;
  final String captionLabel;
  final VoidCallback onQuickSettings;
  final VoidCallback? onPlaylist;
  final VoidCallback onFullscreen;
  final bool fullscreen;

  /// 影院进度条和迷你窗口波形共用同一套读屏时间与步进操作。
  static Widget progressSemantics({
    required VideoPlaybackController video,
    required ValueChanged<int> onSeekBy,
    required Widget child,
  }) {
    final enabled = !video.busy && video.duration > Duration.zero;
    String value(Duration position) =>
        '${formatVideoDuration(position)} / ${formatVideoDuration(video.duration)}';
    final seconds = video.position.inSeconds;
    final total = video.duration.inSeconds;
    return Semantics(
      container: true,
      slider: true,
      enabled: enabled,
      label: '播放进度',
      value: value(video.position),
      increasedValue: value(Duration(seconds: (seconds + 5).clamp(0, total))),
      decreasedValue: value(Duration(seconds: (seconds - 5).clamp(0, total))),
      onIncrease: enabled ? () => onSeekBy(5) : null,
      onDecrease: enabled ? () => onSeekBy(-5) : null,
      excludeSemantics: true,
      child: child,
    );
  }

  static double _height(Size size, bool reading) =>
      size.height < 280 || (reading && size.height <= 560) ? 68 : 84;

  static Rect bounds(
    Size size,
    Offset? anchor, {
    bool reading = false,
    bool mobile = false,
  }) {
    if (mobile) {
      final width = (size.width - 16).clamp(0.0, 640.0);
      final height = size.height < 236 ? 84.0 : 96.0;
      final gap = size.height < 400 ? 6.0 : 14.0;
      return Rect.fromLTWH(
        (size.width - width) / 2,
        size.height - height - gap,
        width,
        height,
      );
    }
    final width = (size.width - 24).clamp(0.0, 540.0);
    final travel = movement(size, reading: reading);
    final dx = (anchor?.dx ?? 0.5) * travel.dx;
    final dy = anchor == null
        ? (travel.dy - (reading ? 0 : size.height * .04)).clamp(0.0, travel.dy)
        : anchor.dy * travel.dy;
    return Rect.fromLTWH(12 + dx, 48 + dy, width, _height(size, reading));
  }

  static Offset movement(Size size, {bool reading = false}) => Offset(
    (size.width - 540 - 24).clamp(0.0, double.infinity),
    (size.height - 48 - _height(size, reading) - 10).clamp(
      0.0,
      double.infinity,
    ),
  );

  @override
  State<CinemaControls> createState() => _CinemaControlsState();
}

class _CinemaControlsState extends State<CinemaControls> {
  bool remaining = false;

  Widget button(
    IconData icon,
    String tooltip,
    VoidCallback action, {
    Key? key,
    double size = 18,
    double width = 30,
    bool primary = false,
    bool skip = false,
  }) => SizedBox(
    width: width,
    height: 36,
    child: IconButton(
      key: key,
      tooltip: tooltip,
      padding: EdgeInsets.zero,
      style: IconButton.styleFrom(
        foregroundColor: primary ? const Color(0xFF202124) : Colors.white,
        backgroundColor: primary ? const Color(0xF5FFFFFF) : null,
        hoverColor: primary ? Colors.black12 : Colors.white12,
        shape: primary
            ? const CircleBorder()
            : RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
      icon: Stack(
        alignment: Alignment.center,
        children: [
          Icon(
            icon,
            size: size,
            color: primary || skip ? null : const Color(0xE0FFFFFF),
            semanticLabel: tooltip,
          ),
          if (skip)
            const ExcludeSemantics(
              child: Padding(
                padding: EdgeInsets.only(top: 3),
                child: Text(
                  '5',
                  style: TextStyle(fontSize: 10, fontWeight: FontWeight.w600),
                ),
              ),
            ),
        ],
      ),
      onPressed: action,
    ),
  );

  Widget time(String label, String tooltip, VoidCallback action, String key) =>
      Tooltip(
        message: tooltip,
        child: InkWell(
          key: Key(key),
          borderRadius: BorderRadius.circular(5),
          onTap: action,
          child: Container(
            width: widget.mobile ? (label.length > 6 ? 68 : 52) : null,
            alignment: widget.mobile ? Alignment.center : null,
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 3),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                label,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: Color(0xD9FFFFFF),
                  fontFeatures: StudioTypography.tabularFigures,
                ),
              ),
            ),
          ),
        ),
      );

  Widget _progressRow(double width, Duration rest, {required bool short}) {
    final video = widget.video;
    return Row(
      children: [
        if (width >= 235)
          time(
            formatVideoDuration(video.position),
            widget.mobile ? '跳转至…' : '跳转至… (⌘J)',
            widget.onJump,
            'cinemaCurrentTime',
          ),
        Expanded(
          child: SizedBox(
            height: widget.mobile
                ? double.infinity
                : short
                ? 28
                : 32,
            child: CinemaControls.progressSemantics(
              video: video,
              onSeekBy: widget.onSeekBy,
              child: widget.scrubber,
            ),
          ),
        ),
        if (width >= 235)
          time(
            remaining
                ? '−${formatVideoDuration(rest.isNegative ? Duration.zero : rest)}'
                : formatVideoDuration(video.duration),
            remaining ? '显示总时长' : '显示剩余时间',
            () => setState(() => remaining = !remaining),
            'cinemaEndTime',
          ),
      ],
    );
  }

  Widget _touchBar(double width, Duration rest) {
    final video = widget.video;
    final wide = width >= 294;
    Widget action(
      String key,
      IconData icon,
      String label,
      VoidCallback? tap, {
      bool primary = false,
    }) => Expanded(
      child: IconButton(
        key: Key(key),
        tooltip: label,
        onPressed: tap,
        padding: EdgeInsets.zero,
        color: Colors.white,
        disabledColor: Colors.white30,
        icon: primary
            ? CircleAvatar(
                radius: 21,
                backgroundColor: Colors.white,
                child: Icon(icon, size: 24, color: Colors.black),
              )
            : Icon(icon, size: 23),
      ),
    );
    return Column(
      children: [
        Expanded(
          flex: 7,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (wide)
                if (widget.onPlaylist != null)
                  action(
                    'cinemaPlaylist',
                    CupertinoIcons.list_bullet,
                    '播放列表',
                    widget.onPlaylist,
                  )
                else
                  action(
                    'cinemaMute',
                    video.muted
                        ? CupertinoIcons.speaker_slash_fill
                        : CupertinoIcons.speaker_2_fill,
                    video.muted ? '取消静音' : '静音',
                    widget.onMute,
                  ),
              if (wide)
                action(
                  'cinemaCaptions',
                  CupertinoIcons.captions_bubble,
                  widget.captionLabel,
                  widget.onCaptions,
                ),
              if (width >= 218)
                action(
                  'cinemaBack10',
                  Icons.replay_10_rounded,
                  '后退 10 秒',
                  video.duration > Duration.zero
                      ? () => widget.onSeekBy(-10)
                      : null,
                ),
              action(
                'cinemaPlayPause',
                video.playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                video.playing ? '暂停' : '播放',
                widget.onPlayPause,
                primary: true,
              ),
              if (width >= 218)
                action(
                  'cinemaForward10',
                  Icons.forward_10_rounded,
                  '前进 10 秒',
                  video.duration > Duration.zero
                      ? () => widget.onSeekBy(10)
                      : null,
                ),
              action(
                'cinemaSettings',
                CupertinoIcons.gear_alt,
                '快速设置',
                widget.onQuickSettings,
              ),
              action(
                'cinemaFullscreen',
                widget.fullscreen
                    ? CupertinoIcons.fullscreen_exit
                    : CupertinoIcons.fullscreen,
                widget.fullscreen ? '退出全屏' : '全屏播放',
                widget.onFullscreen,
              ),
            ],
          ),
        ),
        Expanded(flex: 6, child: _progressRow(width, rest, short: false)),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final video = widget.video;
    // 两端时码使用同一秒刻度，避免 15.06 秒时显示 00:15 和 −00:44。
    final rest = Duration(
      seconds: video.duration.inSeconds - video.position.inSeconds,
    );
    return CinemaMaterial(
      key: const Key('cinemaControls'),
      radius: 18,
      gradient: const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Color(0xA327282B), Color(0xB51B1C20)],
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          if (widget.mobile) return _touchBar(width, rest);
          final compact = width < 420;
          final narrow = width < 244;
          final short = constraints.maxHeight < 80;
          final volume = width >= 356;
          return Stack(
            fit: StackFit.expand,
            clipBehavior: Clip.none,
            children: [
              MouseRegion(
                cursor: SystemMouseCursors.grab,
                child: GestureDetector(
                  key: const Key('cinemaDragHandle'),
                  behavior: HitTestBehavior.opaque,
                  onPanUpdate: (event) => widget.onMove(event.delta),
                  onDoubleTap: widget.onReset,
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: Container(
                      margin: const EdgeInsets.only(top: 5),
                      width: 27,
                      height: 2.5,
                      decoration: BoxDecoration(
                        color: Colors.white30,
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                  ),
                ),
              ),
              Padding(
                padding: EdgeInsets.fromLTRB(
                  compact ? 6 : 13,
                  short ? 9 : 11,
                  compact ? 6 : 13,
                  short ? 1 : 3,
                ),
                child: Column(
                  children: [
                    SizedBox(
                      height: short ? 30 : 36,
                      child: Row(
                        children: [
                          Expanded(
                            child: Row(
                              children: [
                                if (width >= 244)
                                  button(
                                    video.muted
                                        ? CupertinoIcons.speaker_slash_fill
                                        : video.volume < 50
                                        ? CupertinoIcons.speaker_1_fill
                                        : CupertinoIcons.speaker_2_fill,
                                    video.muted ? '取消静音 (M)' : '静音 (M)',
                                    widget.onMute,
                                    key: const Key('cinemaMute'),
                                    size: 17,
                                  ),
                                if (volume)
                                  SizedBox(
                                    width: width >= 510 ? 90 : 76,
                                    child: SliderTheme(
                                      data: SliderTheme.of(context).copyWith(
                                        trackHeight: 3,
                                        activeTrackColor: Colors.white,
                                        inactiveTrackColor: Colors.white30,
                                        thumbColor: Colors.white,
                                        thumbShape: const RoundSliderThumbShape(
                                          enabledThumbRadius: 4.5,
                                        ),
                                        overlayShape:
                                            const RoundSliderOverlayShape(
                                              overlayRadius: 9,
                                            ),
                                      ),
                                      child: Slider(
                                        key: const Key('cinemaVolume'),
                                        max: 100,
                                        value: video.volume,
                                        onChanged: widget.onVolume,
                                      ),
                                    ),
                                  ),
                                if (width >= 470 || (!volume && width >= 280))
                                  PopupMenuButton<double>(
                                    tooltip: '播放速度 (< / >)',
                                    initialValue: video.rate,
                                    onSelected: widget.onRate,
                                    itemBuilder: (_) => [
                                      for (final rate in cinemaRates)
                                        CheckedPopupMenuItem(
                                          checked: rate == video.rate,
                                          value: rate,
                                          height: 34,
                                          child: Text(cinemaRateLabel(rate)),
                                        ),
                                    ],
                                    child: SizedBox(
                                      width: 46,
                                      height: 32,
                                      child: Center(
                                        child: Text(
                                          cinemaRateLabel(video.rate),
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontWeight: FontWeight.w600,
                                            fontSize: 12,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          if (!narrow)
                            button(
                              CupertinoIcons.gobackward,
                              '后退 5 秒 (←)',
                              () => widget.onSeekBy(-5),
                              size: short ? 21 : 23,
                              skip: true,
                              width: compact ? 32 : 42,
                            ),
                          button(
                            video.playing
                                ? CupertinoIcons.pause_fill
                                : CupertinoIcons.play_fill,
                            video.playing ? '暂停 (空格)' : '播放 (空格)',
                            widget.onPlayPause,
                            key: const Key('cinemaPlayPause'),
                            primary: true,
                            size: short ? 15 : 18,
                            width: compact ? 40 : 48,
                          ),
                          if (!narrow)
                            button(
                              CupertinoIcons.goforward,
                              '前进 5 秒 (→)',
                              () => widget.onSeekBy(5),
                              size: short ? 21 : 23,
                              skip: true,
                              width: compact ? 32 : 42,
                            ),
                          Expanded(
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.end,
                              children: [
                                if (width >= 296)
                                  button(
                                    CupertinoIcons.captions_bubble,
                                    widget.captionLabel,
                                    widget.onCaptions,
                                    key: const Key('videoSubtitleLoadMode'),
                                  ),
                                if (widget.onPlaylist != null && width >= 356)
                                  button(
                                    CupertinoIcons.list_bullet,
                                    '播放列表 (P)',
                                    widget.onPlaylist!,
                                    key: const Key('cinemaPlaylist'),
                                  ),
                                button(
                                  CupertinoIcons.gear_alt,
                                  '快速设置 (S)',
                                  widget.onQuickSettings,
                                  key: const Key('cinemaSettings'),
                                  size: 18,
                                ),
                                if (width >= 244)
                                  button(
                                    widget.fullscreen
                                        ? CupertinoIcons.fullscreen_exit
                                        : CupertinoIcons.fullscreen,
                                    widget.fullscreen ? '退出全屏 (F)' : '全屏播放 (F)',
                                    widget.onFullscreen,
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    Expanded(child: _progressRow(width, rest, short: short)),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
