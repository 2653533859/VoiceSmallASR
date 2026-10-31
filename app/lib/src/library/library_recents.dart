/// 最近打开过的资料库。
///
/// 资料库是一个普通文件夹，"切库"本质就是记住几个路径再加一个列表 UI。
/// 只存路径、标题和时间，不存任何内容；路径失效（被移动/删除）时由界面标记出来，
/// 不自动删掉——用户可能只是暂时拔了移动硬盘。
library;

import 'dart:convert';

import 'package:vsasr_app/src/settings/app_settings.dart';

/// 一条最近打开记录。
class RecentLibraryEntry {
  const RecentLibraryEntry({
    required this.path,
    required this.title,
    required this.openedAt,
  });

  final String path;
  final String title;
  final DateTime openedAt;

  /// 解析失败返回 null，单条坏数据不该让整个列表消失。
  static RecentLibraryEntry? fromJson(Object? value) {
    if (value is! Map) return null;
    final Object? path = value['path'];
    if (path is! String || path.trim().isEmpty) return null;
    final Object? title = value['title'];
    final Object? openedAt = value['openedAt'];
    final DateTime stamp = openedAt is String
        ? DateTime.tryParse(openedAt) ??
              DateTime.fromMillisecondsSinceEpoch(0, isUtc: true)
        : DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    return RecentLibraryEntry(
      path: path.trim(),
      title: title is String && title.trim().isNotEmpty
          ? title.trim()
          : path.trim(),
      openedAt: stamp,
    );
  }

  Map<String, Object> toJson() => <String, Object>{
    'path': path,
    'title': title,
    'openedAt': openedAt.toUtc().toIso8601String(),
  };
}

/// 最近资料库的读写。
class LibraryRecentsStore {
  LibraryRecentsStore({required this.preferences, this.maxEntries = 8});

  final PreferenceStore preferences;

  /// 最多记几条。太多反而不好选。
  final int maxEntries;

  static const String preferenceKey = 'library.recents.v1';

  Future<List<RecentLibraryEntry>> load() async {
    final String? raw = await preferences.readString(preferenceKey);
    if (raw == null || raw.trim().isEmpty) return const <RecentLibraryEntry>[];
    try {
      final Object? decoded = jsonDecode(raw);
      if (decoded is! List) return const <RecentLibraryEntry>[];
      final List<RecentLibraryEntry> entries = <RecentLibraryEntry>[];
      for (final Object? item in decoded) {
        final RecentLibraryEntry? entry = RecentLibraryEntry.fromJson(item);
        if (entry != null) entries.add(entry);
      }
      return entries;
    } on Object {
      return const <RecentLibraryEntry>[];
    }
  }

  /// 记一次打开。同一路径会提到最前，并刷新标题与时间。
  Future<List<RecentLibraryEntry>> remember({
    required String path,
    String? title,
    DateTime? now,
  }) async {
    final String trimmed = path.trim();
    if (trimmed.isEmpty) return load();
    final List<RecentLibraryEntry> current = await load();
    final RecentLibraryEntry entry = RecentLibraryEntry(
      path: trimmed,
      title: (title == null || title.trim().isEmpty) ? trimmed : title.trim(),
      openedAt: now ?? DateTime.now(),
    );
    final List<RecentLibraryEntry> next = <RecentLibraryEntry>[
      entry,
      for (final RecentLibraryEntry item in current)
        if (item.path != trimmed) item,
    ];
    final List<RecentLibraryEntry> capped = next.length > maxEntries
        ? next.sublist(0, maxEntries)
        : next;
    await _write(capped);
    return capped;
  }

  Future<List<RecentLibraryEntry>> forget(String path) async {
    final List<RecentLibraryEntry> current = await load();
    final List<RecentLibraryEntry> next = current
        .where((RecentLibraryEntry item) => item.path != path)
        .toList(growable: false);
    await _write(next);
    return next;
  }

  Future<void> _write(List<RecentLibraryEntry> entries) async {
    await preferences.writeString(
      preferenceKey,
      jsonEncode(
        entries.map((RecentLibraryEntry entry) => entry.toJson()).toList(),
      ),
    );
  }
}
