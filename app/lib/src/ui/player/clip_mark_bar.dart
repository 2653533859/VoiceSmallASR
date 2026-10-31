/// 时间线下方的走带控制条：逐帧步进与入出点标记。
///
/// 对标 Vimpo 的 `stepByCount:`（逐帧）与 `markStart` / `markEnd` → `addClip`（片段）。
library;

import 'package:flutter/material.dart';

import 'package:vsasr_app/src/player/clip_marker.dart';

/// 逐帧步进 + 入出点标记的操作条。
class ClipMarkBar extends StatelessWidget {
  const ClipMarkBar({
    super.key,
    required this.position,
    required this.marker,
    this.onStepBack,
    this.onStepForward,
    this.onSaveClip,
  });

  /// 当前播放位置，用于"设为入点/出点"取当前时间。
  final Duration position;

  final ClipMarker marker;

  final VoidCallback? onStepBack;
  final VoidCallback? onStepForward;

  /// 存为片段。仅在入出点完整时可点。
  final VoidCallback? onSaveClip;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return AnimatedBuilder(
      animation: marker,
      builder: (BuildContext context, Widget? _) {
        final Duration? start = marker.markIn;
        final Duration? end = marker.markOut;
        return Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: <Widget>[
            IconButton(
              icon: const Icon(Icons.skip_previous),
              tooltip: '上一帧',
              onPressed: onStepBack,
            ),
            IconButton(
              icon: const Icon(Icons.skip_next),
              tooltip: '下一帧',
              onPressed: onStepForward,
            ),
            const SizedBox(width: 8),
            OutlinedButton(
              onPressed: () => marker.setIn(position),
              child: Text('入点 ${_label(start)}'),
            ),
            OutlinedButton(
              onPressed: () => marker.setOut(position),
              child: Text('出点 ${_label(end)}'),
            ),
            FilledButton(
              onPressed: marker.hasFullRange ? onSaveClip : null,
              child: const Text('存为片段'),
            ),
            TextButton(
              onPressed: (start == null && end == null) ? null : marker.clear,
              child: const Text('清除'),
            ),
            if (marker.length != null)
              Text(
                '区间 ${formatClipTimestamp(marker.length!)}',
                style: theme.textTheme.bodySmall,
              ),
          ],
        );
      },
    );
  }

  String _label(Duration? value) =>
      value == null ? '—' : formatClipTimestamp(value);
}
