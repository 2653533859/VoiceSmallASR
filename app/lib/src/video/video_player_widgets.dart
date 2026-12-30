/// 视频播放器及字幕显示相关的纯 UI 组件。
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:vsasr_app/src/asr/segment.dart';
import 'package:vsasr_app/src/settings/app_settings.dart';
import 'package:vsasr_app/src/subtitles/subtitle_style.dart';
import 'package:vsasr_app/src/settings/ui_language.dart';
import 'package:vsasr_app/src/settings/ui_strings.dart';
import 'package:vsasr_app/src/ui/theme/studio_theme.dart';
import 'package:vsasr_app/src/video/subtitle_line_split.dart';
import 'package:vsasr_app/src/video/video_playback_controller.dart';
import 'package:vsasr_app/src/video/video_timeline.dart';

extension on VideoSubtitleDisplayMode {
  String labelIn(AppStrings strings) => switch (this) {
    VideoSubtitleDisplayMode.off => strings.ui('关闭'),
    VideoSubtitleDisplayMode.original => strings.ui('原文'),
    VideoSubtitleDisplayMode.translation => strings.ui('译文'),
    VideoSubtitleDisplayMode.bilingual => strings.ui('双语'),
  };
}

/// 影院字幕先按可用宽度排版。浮条和进度预览用同一份行高留出空间，
/// 避免用固定的“两行字幕”高度压缩长句。工作室仍用自己的监看布局。
class CinemaCaptionLayout {
  CinemaCaptionLayout._(this.text, this.height, this.padding);

  final Widget text;
  final double height;
  final EdgeInsets padding;

  static const gutter = 9.0;

  static CinemaCaptionLayout? measure(
    BuildContext context, {
    required Segment? current,
    String? embeddedText,
    required VideoSubtitleDisplayMode mode,
    required SubtitleStyle style,
    required double width,
  }) {
    final List<SubtitleLine> lines;
    if (embeddedText != null) {
      if (embeddedText.isEmpty) return null;
      // 保留片源换行。内嵌文字没有原译文标记，不推断语种或写入文稿。
      lines = [SubtitleLine(embeddedText, isTranslation: false)];
    } else {
      if (current == null || mode == VideoSubtitleDisplayMode.off) return null;
      lines = subtitleLinesForSegment(
        current,
        mode,
        order: style.bilingualOrder,
      );
    }
    if (lines.isEmpty) return null;
    final padding = style.boxEnabled
        ? const EdgeInsets.symmetric(horizontal: 9, vertical: 6)
        : EdgeInsets.all(2 + style.outlineWidth);
    final limit = (width - gutter * 2 - padding.horizontal).clamp(
      1.0,
      double.infinity,
    );
    final paired = lines.length > 1 && lines.any((line) => line.isTranslation);
    final children = <Widget>[];
    var height = padding.vertical;
    for (final line in lines) {
      final translated = line.isTranslation;
      final bold = translated ? style.effectiveSecondaryBold : style.bold;
      final secondary =
          translated &&
          paired &&
          !style.hasSecondaryOverride &&
          style.textColor == 0xFFFFFFFF &&
          style.boxEnabled &&
          !MediaQuery.highContrastOf(context);
      final type = (Theme.of(context).textTheme.bodyMedium ?? const TextStyle())
          .merge(
            TextStyle(
              decoration: TextDecoration.none,
              color: secondary
                  ? const Color(0xFFE0E8F1)
                  : translated
                  ? style.effectiveSecondaryForeground
                  : style.foreground,
              fontSize: translated
                  ? style.effectiveSecondaryFontSize
                  : style.fontSize,
              fontFamily: style.fontFamily,
              fontWeight: bold || MediaQuery.boldTextOf(context)
                  ? FontWeight.w700
                  : paired && !translated
                  ? FontWeight.w500
                  : FontWeight.w400,
              height: 1.26,
            ),
          );
      final painter = TextPainter(
        text: TextSpan(text: line.text, style: type),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        locale: Localizations.maybeLocaleOf(context),
        textAlign: TextAlign.center,
      )..layout(maxWidth: limit);
      var lineWidth = limit;
      // 尾行只有几个字时稍微平衡两行。仅在不增加行数的情况下采用。
      final metrics = painter.computeLineMetrics();
      if (metrics.length == 2 &&
          metrics.last.width < limit * .5 &&
          !line.text.contains('\n')) {
        final fullHeight = painter.height;
        final balanced = (painter.maxIntrinsicWidth * .60).ceilToDouble().clamp(
          1.0,
          limit,
        );
        painter.layout(maxWidth: balanced);
        if (painter.height <= fullHeight) {
          lineWidth = balanced;
        } else {
          painter.layout(maxWidth: limit);
        }
      }
      if (children.isNotEmpty) {
        height += 3;
        children.add(const SizedBox(height: 3));
      }
      height += painter.height;
      painter.dispose();
      children.add(
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: lineWidth),
          child: buildOutlinedText(
            line.text,
            style: type,
            outlineWidth: translated
                ? style.effectiveSecondaryOutlineWidth
                : style.outlineWidth,
            outlineColor: style.outline,
          ),
        ),
      );
    }
    return CinemaCaptionLayout._(
      Column(mainAxisSize: MainAxisSize.min, children: children),
      height,
      padding,
    );
  }
}

class VideoSurface extends StatelessWidget {
  const VideoSurface({
    super.key,
    required this.controller,
    required this.current,
    required this.style,
    required this.displayMode,
    required this.controls,
    required this.quarterTurns,
    this.showEmbeddedSubtitles = true,
    this.fit = BoxFit.contain,
    this.aspectRatio,
    this.videoAlignment = Alignment.center,
    this.cinemaCaption,
    this.subtitleInsets = EdgeInsets.zero,
    this.compactSubtitles = false,
    this.onFullscreenReady,
    this.backdrop,
    this.onSubtitleTap,
    this.onSubtitleDoubleTap,
    this.onRetryNetwork,
    this.backgroundColor = StudioColors.playerStage,
  });

  final VideoPlaybackController controller;
  final Segment? current;
  final SubtitleStyle style;
  final VideoSubtitleDisplayMode displayMode;
  final bool showEmbeddedSubtitles;
  final Widget? controls;
  final int quarterTurns;
  final BoxFit fit;
  final double? aspectRatio;
  final Alignment videoAlignment;
  final CinemaCaptionLayout? cinemaCaption;
  final EdgeInsets subtitleInsets;
  final bool compactSubtitles;

  /// 「只有声音」时压在画面之上的占位内容（波形）。
  ///
  /// 放在播放器覆盖层的最底下：字幕与控制条仍在它上面，所以波形不会挡住
  /// 任何操作。不放在画面下层——无画面的音轨，其贴图是否透明取决于平台后端，
  /// 押在"透明"上不如自己盖一层确定。
  final Widget? backdrop;
  final VoidCallback? onSubtitleTap;
  final VoidCallback? onSubtitleDoubleTap;
  final VoidCallback? onRetryNetwork;
  final Color backgroundColor;

  /// 把 media_kit 的全屏开关交给调用方保存，供「打开视频时全屏」用。
  ///
  /// 这个回调只能在 overlay 构建时拿到（它是 `VideoState` 上的方法），
  /// 页面自己创建不了，所以只能从这里往上传。
  final void Function(Future<void> Function() toggleFullscreen)?
  onFullscreenReady;

  @override
  Widget build(BuildContext context) {
    final caption = cinemaCaption;
    final List<SubtitleLine> subtitleLines = current == null || caption != null
        ? const <SubtitleLine>[]
        : subtitleLinesForSegment(
            current!,
            displayMode,
            order: style.bilingualOrder,
          );
    final wrapBilingual =
        displayMode == VideoSubtitleDisplayMode.bilingual &&
        subtitleLines.length > 1 &&
        subtitleLines.any((line) => line.isTranslation) &&
        !MediaQuery.accessibleNavigationOf(context);

    double lineWidth(double width) {
      // 低矮窗口先给双语留出两行，避免换成四五行后整体缩成一小块。
      if (compactSubtitles) return width * 1.8;
      // 窄画面允许一行排下约 24 个默认字号的汉字，额外缩放最多 20%。
      return wrapBilingual ? 432.0.clamp(width, width * 1.25) : width;
    }

    final Widget? subtitle = caption == null && subtitleLines.isEmpty
        ? null
        : Positioned.fill(
            left: subtitleInsets.left,
            right: subtitleInsets.right,
            top: subtitleInsets.top,
            bottom: subtitleInsets.bottom,
            child: IgnorePointer(
              ignoring: onSubtitleTap == null && onSubtitleDoubleTap == null,
              child: Align(
                alignment: style.position.alignment,
                child: Padding(
                  padding: caption != null
                      ? const EdgeInsets.symmetric(
                          horizontal: CinemaCaptionLayout.gutter,
                        )
                      : EdgeInsets.fromLTRB(
                          compactSubtitles ? 8 : 16,
                          style.position == SubtitlePosition.bottom
                              ? 0
                              : compactSubtitles
                              ? 2
                              : 20,
                          compactSubtitles ? 8 : 16,
                          style.position == SubtitlePosition.bottom
                              ? style.bottomMargin
                              : compactSubtitles
                              ? 2
                              : 20,
                        ),
                  child: DecoratedBox(
                    key: const Key('playerSubtitlePlate'),
                    decoration: BoxDecoration(
                      color: style.boxEnabled
                          ? style.background
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Padding(
                      padding:
                          caption?.padding ??
                          EdgeInsets.symmetric(
                            horizontal: style.boxEnabled
                                ? (compactSubtitles ? 7 : 12)
                                : 2,
                            vertical: style.boxEnabled
                                ? (compactSubtitles ? 3 : 8)
                                : 2,
                          ),
                      child: GestureDetector(
                        key: const Key('playerSubtitleText'),
                        behavior: HitTestBehavior.opaque,
                        onTap: onSubtitleTap,
                        onDoubleTap: onSubtitleDoubleTap,
                        // macOS 动态字幕不参与逐帧语义树重建，文稿仍可供辅助功能读取。
                        child: ExcludeSemantics(
                          excluding: Platform.isMacOS,
                          // 内嵌文字没有可滚动的文稿，矮窗口需同时看完整句。
                          child: caption != null && current == null
                              ? FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: caption.text,
                                )
                              : caption != null
                              ? SingleChildScrollView(
                                  key: ObjectKey(current),
                                  primary: false,
                                  child: caption.text,
                                )
                              : LayoutBuilder(
                                  builder: (context, bounds) => FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: ConstrainedBox(
                                      constraints: BoxConstraints(
                                        maxWidth: lineWidth(bounds.maxWidth),
                                      ),
                                      child: _monitorText(subtitleLines),
                                    ),
                                  ),
                                ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );

    final embedded = Platform.isAndroid && showEmbeddedSubtitles
        ? controller.embeddedSubtitleView(MediaQuery.textScalerOf(context))
        : null;
    final Widget stage = controller.filePath == null
        ? Center(
            child: Text(
              context.ui('打开视频开始播放'),
              style: const TextStyle(color: Colors.white70),
            ),
          )
        : RotatedBox(
            key: const Key('videoRotation'),
            quarterTurns: quarterTurns,
            child: controller.buildVideo(
              showEmbeddedSubtitles: showEmbeddedSubtitles && embedded == null,
              fit: fit,
              alignment: videoAlignment,
              aspectRatio: aspectRatio,
              overlayBuilder: (Future<void> Function() toggleFullscreen) {
                onFullscreenReady?.call(toggleFullscreen);
                return RotatedBox(
                  key: const Key('videoOverlayRotation'),
                  quarterTurns: (4 - quarterTurns) % 4,
                  child: Stack(
                    fit: StackFit.expand,
                    children: <Widget>[
                      // 波形先铺，字幕与控制条压在上面。
                      if (backdrop != null) Positioned.fill(child: backdrop!),
                      if (embedded != null)
                        Positioned.fill(
                          child: IgnorePointer(
                            child: Padding(
                              padding: subtitleInsets,
                              child: LayoutBuilder(
                                builder: (context, box) => FittedBox(
                                  alignment: Alignment.bottomCenter,
                                  fit: BoxFit.scaleDown,
                                  child: SizedBox(
                                    width: box.maxWidth,
                                    child: embedded,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        )
                      else
                        ?subtitle,
                      if (controls != null)
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          child: DecoratedBox(
                            decoration: const BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: <Color>[
                                  Colors.transparent,
                                  Color(0xD9000000),
                                ],
                              ),
                            ),
                            child: Theme(
                              data: ThemeData.dark(useMaterial3: true),
                              child: VideoPlaybackControlsScope(
                                toggleFullscreen: toggleFullscreen,
                                child: controls!,
                              ),
                            ),
                          ),
                        ),
                      if (controller.busy)
                        const Center(
                          child: SizedBox(
                            width: 24,
                            height: 24,
                            child: CircularProgressIndicator(strokeWidth: 2.5),
                          ),
                        ),
                      if (controller.errorText case final error?)
                        _playbackError(context, error),
                    ],
                  ),
                );
              },
            ),
          );

    return ColoredBox(color: backgroundColor, child: stage);
  }

  Widget _monitorText(List<SubtitleLine> lines) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      for (final line in lines)
        buildOutlinedText(
          line.text,
          style: TextStyle(
            color: line.isTranslation
                ? style.effectiveSecondaryForeground
                : style.foreground,
            fontSize: line.isTranslation
                ? style.effectiveSecondaryFontSize
                : style.fontSize,
            fontFamily: style.fontFamily,
            fontWeight:
                (line.isTranslation ? style.effectiveSecondaryBold : style.bold)
                ? FontWeight.w700
                : FontWeight.w400,
            height: 1.35,
          ),
          outlineWidth: line.isTranslation
              ? style.effectiveSecondaryOutlineWidth
              : style.outlineWidth,
          outlineColor: style.outline,
        ),
    ],
  );

  Widget _playbackError(BuildContext context, String error) {
    final retry = controller.networkFailed && onRetryNetwork != null
        ? TextButton.icon(
            key: const Key('retryNetworkPlayback'),
            onPressed: controller.busy ? null : onRetryNetwork,
            icon: const Icon(Icons.refresh_rounded, size: 16),
            label: Text(context.ui('重试')),
          )
        : null;
    return LayoutBuilder(
      builder: (context, bounds) {
        final compact = bounds.maxHeight < 250 || bounds.maxWidth < 280;
        final title = Text(
          context.ui('播放失败'),
          style: const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w700,
          ),
        );
        return Center(
          child: Container(
            key: const Key('videoErrorState'),
            constraints: const BoxConstraints(maxWidth: 360),
            margin: EdgeInsets.all(compact ? 8 : 24),
            padding: EdgeInsets.symmetric(
              horizontal: 18,
              vertical: compact ? 4 : 14,
            ),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: .78),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.white24),
            ),
            child: compact && retry != null
                ? Tooltip(
                    message: context.ui(error),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [title, const SizedBox(width: 12), retry],
                      ),
                    ),
                  )
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (!compact) ...[
                        const Icon(
                          Icons.error_outline_rounded,
                          color: Colors.orangeAccent,
                          size: 24,
                        ),
                        const SizedBox(height: 8),
                      ],
                      title,
                      const SizedBox(height: 4),
                      Flexible(
                        child: Text(
                          context.ui(error),
                          textAlign: TextAlign.center,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 12,
                          ),
                        ),
                      ),
                      if (retry != null) ...[const SizedBox(height: 8), retry],
                    ],
                  ),
          ),
        );
      },
    );
  }
}

class VideoPlaybackControlsScope extends InheritedWidget {
  const VideoPlaybackControlsScope({
    super.key,
    required this.toggleFullscreen,
    required super.child,
  });

  final Future<void> Function() toggleFullscreen;

  static Future<void> Function() of(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<VideoPlaybackControlsScope>()!
      .toggleFullscreen;

  @override
  bool updateShouldNotify(VideoPlaybackControlsScope oldWidget) => false;
}

class VideoPlaybackControls extends StatelessWidget {
  const VideoPlaybackControls({
    super.key,
    required this.controller,
    required this.hasSubtitles,
    required this.subtitleDisplayMode,
    required this.onSubtitleDisplayModeChanged,
    required this.translationEnabled,
    required this.onTranslationEnabledChanged,
    this.onPrevious,
    this.onNext,
    this.progressOverride,
  });

  final VideoPlaybackController controller;
  final bool hasSubtitles;
  final VideoSubtitleDisplayMode subtitleDisplayMode;
  final ValueChanged<VideoSubtitleDisplayMode> onSubtitleDisplayModeChanged;
  final bool translationEnabled;
  final ValueChanged<bool> onTranslationEnabledChanged;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;

  /// 自定义进度条。为空时用默认的 [Slider]。
  ///
  /// 用注入而不是让控件直接依赖片段数据：片段高亮属于资料库语义，
  /// 这一层只该负责"进度条长什么样"，不该认识 `LibraryClip`。
  final Widget? progressOverride;

  @override
  Widget build(BuildContext context) {
    final Future<void> Function() toggleFullscreen =
        VideoPlaybackControlsScope.of(context);
    final double total =
        controller.duration.inMicroseconds / Duration.microsecondsPerSecond;
    final double current =
        controller.position.inMicroseconds / Duration.microsecondsPerSecond;
    final double max = total > 0 ? total : 1;
    final Widget subtitleMenu = PopupMenuButton<VideoSubtitleDisplayMode>(
      key: const Key('videoSubtitleMode'),
      enabled: hasSubtitles,
      initialValue: subtitleDisplayMode,
      tooltip: context.ui('字幕显示：%1', <Object>[
        subtitleDisplayMode.labelIn(context.strings),
      ]),
      onSelected: onSubtitleDisplayModeChanged,
      itemBuilder: (BuildContext context) =>
          <PopupMenuEntry<VideoSubtitleDisplayMode>>[
            for (final VideoSubtitleDisplayMode mode
                in VideoSubtitleDisplayMode.values)
              CheckedPopupMenuItem<VideoSubtitleDisplayMode>(
                key: Key('videoSubtitleMode-${mode.name}'),
                value: mode,
                checked: mode == subtitleDisplayMode,
                child: Text(mode.labelIn(context.strings)),
              ),
          ],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Semantics(
          label: context.ui('字幕显示：%1', <Object>[
            subtitleDisplayMode.labelIn(context.strings),
          ]),
          child: ExcludeSemantics(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                const Icon(Icons.closed_caption_outlined, size: 20),
                const SizedBox(width: 4),
                Text(
                  context.ui('字幕：%1', <Object>[
                    subtitleDisplayMode.labelIn(context.strings),
                  ]),
                ),
                const Icon(Icons.arrow_drop_down),
              ],
            ),
          ),
        ),
      ),
    );
    final Widget rateMenu = PopupMenuButton<double>(
      key: const Key('videoPlaybackRate'),
      initialValue: controller.rate,
      tooltip: context.ui('播放倍速：%1x', <Object>[controller.rate]),
      onSelected: (double rate) => unawaited(controller.setRate(rate)),
      itemBuilder: (BuildContext context) => <PopupMenuEntry<double>>[
        for (final double rate in const <double>[
          0.5,
          0.75,
          1.0,
          1.25,
          1.5,
          2.0,
        ])
          PopupMenuItem<double>(
            key: Key('videoPlaybackRate-$rate'),
            value: rate,
            child: Text('${rate}x'),
          ),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Semantics(
          label: '播放倍速：${controller.rate}x',
          child: ExcludeSemantics(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                const Icon(Icons.speed, size: 20),
                const SizedBox(width: 4),
                Text('${controller.rate}x'),
                const Icon(Icons.arrow_drop_down),
              ],
            ),
          ),
        ),
      ),
    );
    final String currentLabel = formatVideoDuration(controller.position);
    final String totalLabel = formatVideoDuration(controller.duration);
    final bool canSeek = total > 0 && !controller.busy;
    final Duration increasedPosition =
        controller.position + const Duration(seconds: 10) > controller.duration
        ? controller.duration
        : controller.position + const Duration(seconds: 10);
    final Duration decreasedPosition =
        controller.position > const Duration(seconds: 10)
        ? controller.position - const Duration(seconds: 10)
        : Duration.zero;
    final Widget position = Semantics(
      container: true,
      label: context.ui('当前播放位置'),
      value: '$currentLabel / $totalLabel',
      child: ExcludeSemantics(child: Text('$currentLabel / $totalLabel')),
    );
    final Widget progress = Semantics(
      slider: true,
      enabled: canSeek,
      container: true,
      explicitChildNodes: true,
      label: context.ui('播放进度'),
      value: '$currentLabel / $totalLabel',
      increasedValue: '${formatVideoDuration(increasedPosition)} / $totalLabel',
      decreasedValue: '${formatVideoDuration(decreasedPosition)} / $totalLabel',
      hint: context.ui('拖动调整播放位置，每次增减 10 秒'),
      onIncrease: canSeek
          ? () => unawaited(
              controller.seek(
                controller.position + const Duration(seconds: 10),
              ),
            )
          : null,
      onDecrease: canSeek
          ? () => unawaited(
              controller.seek(
                controller.position - const Duration(seconds: 10),
              ),
            )
          : null,
      excludeSemantics: true,
      child: SliderTheme(
        key: const Key('videoProgressTheme'),
        data: SliderTheme.of(context).copyWith(
          trackHeight: 3,
          activeTrackColor: StudioColors.primary,
          inactiveTrackColor: Colors.white.withValues(alpha: 0.22),
          thumbColor: Colors.white,
          thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
          overlayShape: const RoundSliderOverlayShape(overlayRadius: 11),
        ),
        child:
            progressOverride ??
            Slider(
              value: current.clamp(0.0, max),
              max: max,
              onChanged: canSeek
                  ? (double value) => unawaited(
                      controller.seek(
                        Duration(
                          microseconds: (value * Duration.microsecondsPerSecond)
                              .round(),
                        ),
                      ),
                    )
                  : null,
            ),
      ),
    );
    Widget timeline() => Expanded(child: progress);
    final Widget previous = IconButton(
      tooltip: context.ui('上一个视频'),
      onPressed: controller.busy ? null : onPrevious,
      icon: const Icon(Icons.skip_previous),
    );
    final Widget play = IconButton(
      tooltip: controller.playing ? context.ui('暂停') : context.ui('播放'),
      onPressed: controller.busy
          ? null
          : () => unawaited(controller.playOrPause()),
      icon: Icon(controller.playing ? Icons.pause : Icons.play_arrow),
    );
    final Widget next = IconButton(
      tooltip: context.ui('下一个视频'),
      onPressed: controller.busy ? null : onNext,
      icon: const Icon(Icons.skip_next),
    );
    final Widget fullscreen = IconButton(
      tooltip: context.ui('切换全屏'),
      onPressed: () => unawaited(toggleFullscreen()),
      icon: const Icon(Icons.fullscreen),
    );
    final Widget translationToggle = IconButton(
      key: const Key('videoTranslationToggle'),
      tooltip: translationEnabled
          ? context.ui('关闭自动翻译字幕')
          : context.ui('开启自动翻译字幕'),
      onPressed: controller.busy
          ? null
          : () => onTranslationEnabledChanged(!translationEnabled),
      icon: Icon(
        translationEnabled ? Icons.translate : Icons.translate_outlined,
      ),
    );
    // 走带分组的两段式：左边「上一个/播放/下一个」，右边「字幕/翻译/倍速/全屏」，
    // 中间腾给进度条。之前是九个控件一字排开，找按钮只能靠扫。
    final Widget transport = Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[previous, play, next],
    );
    final Widget options = Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[subtitleMenu, translationToggle, rateMenu, fullscreen],
    );
    return DecoratedBox(
      key: const Key('videoControlBar'),
      decoration: const BoxDecoration(
        color: StudioColors.playerControlBar,
        border: Border(top: BorderSide(color: StudioColors.playerDivider)),
      ),
      // 控制条是深色底，图标和文字必须翻成浅色，否则沿用主题的深色前景会看不见。
      child: IconTheme.merge(
        data: const IconThemeData(color: StudioColors.playerText, size: 20),
        child: DefaultTextStyle.merge(
          style: const TextStyle(
            color: StudioColors.playerTextMuted,
            fontSize: 12,
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 2, 8, 4),
            child: LayoutBuilder(
              builder: (BuildContext context, BoxConstraints constraints) {
                if (constraints.maxWidth < 720) {
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          transport,
                          const SizedBox(width: 6),
                          position,
                          timeline(),
                        ],
                      ),
                      Align(alignment: Alignment.centerRight, child: options),
                    ],
                  );
                }
                return Row(
                  children: <Widget>[
                    transport,
                    const SizedBox(width: 8),
                    position,
                    const SizedBox(width: 12),
                    timeline(),
                    const SizedBox(width: 12),
                    options,
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class VideoSubtitleList extends StatelessWidget {
  const VideoSubtitleList({
    super.key,
    required this.controller,
    required this.result,
    required this.displayMode,
  });

  final VideoPlaybackController controller;
  final TranscriptionResult result;
  final VideoSubtitleDisplayMode displayMode;

  @override
  Widget build(BuildContext context) {
    final Segment? current = activeSegment(
      result.segments,
      controller.position,
    );
    return ListView.separated(
      padding: const EdgeInsets.only(bottom: 12),
      itemCount: result.segments.length,
      separatorBuilder: (BuildContext context, int index) =>
          const Divider(height: 1),
      itemBuilder: (BuildContext context, int index) {
        final Segment segment = result.segments[index];
        final String translation = (segment.translation ?? '').trim();
        final bool showOriginal =
            displayMode == VideoSubtitleDisplayMode.original ||
            displayMode == VideoSubtitleDisplayMode.bilingual;
        final bool showTranslation =
            displayMode == VideoSubtitleDisplayMode.translation ||
            displayMode == VideoSubtitleDisplayMode.bilingual;
        final bool selected =
            identical(segment, current) ||
            (current != null &&
                segment.index == current.index &&
                segment.start == current.start);
        return _FollowCurrentSegment(
          follow: selected,
          child: ListTile(
            dense: true,
            selected: selected,
            title: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                if (showOriginal && (segment.speaker ?? '').trim().isNotEmpty)
                  Text(
                    '【${segment.speaker!.trim()}】',
                    style: Theme.of(context).textTheme.labelMedium,
                  ),
                if (showOriginal) Text(segment.text),
                if (showTranslation && translation.isNotEmpty)
                  Text(
                    translation,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: Theme.of(context).colorScheme.primary,
                    ),
                  )
                else if (showTranslation && !showOriginal)
                  Text(
                    context.ui('暂无译文'),
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: Theme.of(context).colorScheme.outline,
                    ),
                  ),
              ],
            ),
            subtitle: Text(
              '${formatVideoDuration(Duration(milliseconds: (segment.start * 1000).round()))} → '
              '${formatVideoDuration(Duration(milliseconds: (segment.end * 1000).round()))}',
            ),
            onTap: () => unawaited(
              controller.seek(
                Duration(
                  microseconds: (segment.start * Duration.microsecondsPerSecond)
                      .round(),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// 播放到哪一句就把哪一句滚进视野。
///
/// `Scrollable.ensureVisible` 自己会判断：已经可见就不动，所以用户手动翻看
/// 别的句子时不会被强行拽回去，只有当前句滚出视野才拉回来。
class _FollowCurrentSegment extends StatefulWidget {
  const _FollowCurrentSegment({required this.follow, required this.child});

  final bool follow;
  final Widget child;

  @override
  State<_FollowCurrentSegment> createState() => _FollowCurrentSegmentState();
}

class _FollowCurrentSegmentState extends State<_FollowCurrentSegment> {
  @override
  void initState() {
    super.initState();
    if (widget.follow) _ensureVisible();
  }

  @override
  void didUpdateWidget(_FollowCurrentSegment oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.follow && !oldWidget.follow) _ensureVisible();
  }

  void _ensureVisible() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      Scrollable.ensureVisible(
        context,
        alignment: 0.4,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      );
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

String formatVideoDuration(Duration duration) {
  final int totalSeconds = duration.inSeconds;
  final String hours = (totalSeconds ~/ 3600).toString().padLeft(2, '0');
  final String minutes = ((totalSeconds % 3600) ~/ 60).toString().padLeft(
    2,
    '0',
  );
  final String seconds = (totalSeconds % 60).toString().padLeft(2, '0');
  return totalSeconds >= 3600
      ? '$hours:$minutes:$seconds'
      : '$minutes:$seconds';
}

String subtitleTextForSegment(
  Segment segment,
  VideoSubtitleDisplayMode mode, {
  SubtitleBilingualOrder order = SubtitleBilingualOrder.originalFirst,
}) {
  return subtitleLinesForSegment(
    segment,
    mode,
    order: order,
  ).map((SubtitleLine line) => line.text).join('\n');
}
