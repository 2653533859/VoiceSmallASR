/// 入点/出点标记与片段生成。
///
/// 对标 Vimpo 的 `markStart` / `markEnd` → `addClip`：先标记入点和出点，
/// 再存成 [LibraryClip] 写回资料库条目。这里只管状态与校验，不碰磁盘。
library;

import 'package:flutter/foundation.dart';

import 'package:vsasr_app/src/library/media_library_item.dart';

/// 把时长格式化成 `mm:ss.s`，用于入出点按钮上的时间显示。
String formatClipTimestamp(Duration value) {
  final int totalMs = value < Duration.zero ? 0 : value.inMilliseconds;
  final int minutes = totalMs ~/ 60000;
  final int seconds = (totalMs % 60000) ~/ 1000;
  final int tenths = (totalMs % 1000) ~/ 100;
  final String mm = minutes.toString().padLeft(2, '0');
  final String ss = seconds.toString().padLeft(2, '0');
  return '$mm:$ss.$tenths';
}

/// 精剪与片段列表显示到毫秒，避免一帧内的两个标记显示为相同时间。
String formatEditTimecode(Duration value) {
  final ms = value.isNegative ? 0 : value.inMilliseconds;
  String two(int n) => n.toString().padLeft(2, '0');
  final hours = ms ~/ 3600000;
  final minutes = two(ms ~/ 60000 % 60);
  final seconds = two(ms ~/ 1000 % 60);
  return "${hours == 0 ? '' : '${two(hours)}:'}$minutes:$seconds.${(ms % 1000).toString().padLeft(3, '0')}";
}

/// 入出点标记状态。
class ClipMarker extends ChangeNotifier {
  Duration? _markIn;
  Duration? _markOut;

  Duration? get markIn => _markIn;

  Duration? get markOut => _markOut;

  /// 入点和出点都已设置，且出点晚于入点。
  bool get hasFullRange {
    final Duration? start = _markIn;
    final Duration? end = _markOut;
    if (start == null || end == null) return false;
    return end > start;
  }

  /// 当前标记区间的长度，不完整时为 null。
  Duration? get length {
    if (!hasFullRange) return null;
    return _markOut! - _markIn!;
  }

  /// 设置入点。晚于已设的出点时返回 false 且不改动状态。
  bool setIn(Duration value) {
    final Duration? end = _markOut;
    if (value < Duration.zero) return false;
    if (end != null && value >= end) return false;
    _markIn = value;
    notifyListeners();
    return true;
  }

  /// 设置出点。早于（等于）已设的入点时返回 false 且不改动状态。
  bool setOut(Duration value) {
    final Duration? start = _markIn;
    if (value < Duration.zero) return false;
    if (start != null && value <= start) return false;
    _markOut = value;
    notifyListeners();
    return true;
  }

  /// 同时设置一对入出点，顺序不对时自动交换。
  void setRange(Duration a, Duration b) {
    final Duration low = a < b ? a : b;
    final Duration high = a < b ? b : a;
    _markIn = low < Duration.zero ? Duration.zero : low;
    _markOut = high < Duration.zero ? Duration.zero : high;
    notifyListeners();
  }

  void clear() {
    if (_markIn == null && _markOut == null) return;
    _markIn = null;
    _markOut = null;
    notifyListeners();
  }

  /// 生成片段。区间不完整时返回 null。
  LibraryClip? toClip({String? label}) {
    if (!hasFullRange) return null;
    return LibraryClip(start: _markIn!, end: _markOut!, label: label);
  }
}
