/// 持久化的应用设置与配置读取。
library;

import 'dart:convert';
import 'package:vsasr_app/src/library/watch_history.dart';
import 'package:vsasr_app/src/library/media_library_item.dart';
import 'package:vsasr_app/src/video/media_source.dart';
import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:flutter/material.dart';
import 'package:vsasr_app/src/ui/theme/studio_theme.dart';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:vsasr_app/src/asr/asr_config.dart';
import 'package:vsasr_app/src/asr/asr_models.dart';
import 'package:vsasr_app/src/download/browser_cookies.dart';
import 'package:vsasr_app/src/download/download_models.dart';
import 'package:vsasr_app/src/settings/ui_language.dart';
import 'package:vsasr_app/src/video/watermark.dart';
import 'package:vsasr_app/src/settings/translation_secrets.dart';
import 'package:vsasr_app/src/subtitles/subtitle_style.dart';
import 'package:vsasr_app/src/translation/api_provider.dart';

const String _languageKey = 'settings.asr.language';
const String _asrModelKey = 'settings.asr.model_id';
const String _useItnKey = 'settings.asr.use_itn';
const String _numThreadsKey = 'settings.asr.num_threads';
const String _inputGainDbKey = 'settings.asr.input_gain_db';
const String _partialIntervalKey = 'settings.asr.partial_interval';
const String _vadThresholdKey = 'settings.vad.threshold';
const String _minSilenceDurationKey = 'settings.vad.min_silence_duration';
const String _minSpeechDurationKey = 'settings.vad.min_speech_duration';
const String _maxSpeechDurationKey = 'settings.vad.max_speech_duration';
const String _offlineModeKey = 'settings.model.offline_mode';
const String _translationEndpointKey = 'settings.translation.endpoint';
const String _translationModelKey = 'settings.translation.model';
const String _translationTargetLanguageKey =
    'settings.translation.target_language';
const String _translationGlossaryKey = 'settings.translation.glossary';
const String _autoGlossaryKey = 'settings.translation.auto_glossary';
const String _glossaryLearnedVideosKey =
    'settings.translation.glossary_learned_videos';
const String _translationReasoningEffortKey =
    'settings.translation.reasoning_effort';
const String _translationMaxConcurrencyKey =
    'settings.translation.max_concurrency';
const String _translationPromptTemplateKey =
    'settings.translation.prompt_template';
const String _translationContextWindowKey = 'settings.translation.context_window_size';
const String _translationCustomPromptKey = 'settings.translation.custom_prompt';
const String _translationProviderPresetsKey =
    'settings.translation.provider_presets';
const String _themeModeKey = 'settings.appearance.theme_mode';
const String _themeAccentKey = 'settings.appearance.theme_accent';
const String _libraryPathKey = 'settings.library.current_path';
const String _subtitleStyleKey = 'settings.video.subtitle_style';
const String _readerPrefsKey = 'settings.video.reader';
const String _videoSubtitlesEnabledKey = 'settings.video.subtitles_enabled';
const String _videoSubtitleDisplayModeKey =
    'settings.video.subtitle_display_mode';
const String _videoTranslationEnabledKey = 'settings.video.translation_enabled';
const String _videoSubtitleCacheEnabledKey =
    'settings.video.subtitle_cache_enabled';
const String _recentProjectsKey = 'settings.projects.recent';

/// 通用设置（Vimpo「通用」页）的持久化键。
const String _autoCheckUpdateKey = 'settings.update.auto_check';
const String _exportQualityKey = 'settings.video.export_quality';
const String _smartBreaksKey = 'settings.subtitles.smart_breaks';

/// 更新清单地址。留空表示用内置默认地址（本仓库的 GitHub Releases）。
const String _updateManifestKey = 'settings.update.manifest_url';

/// 导出时叠加的用户文字水印。
const String _watermarkKey = 'settings.export.watermark';

/// 界面语言。存语言标签（`zh-Hans` / `en` / `system`），不存枚举序号。
const String _uiLanguageKey = 'settings.ui.language';

/// AI 建议（找精彩片段）的偏好键。
const String _highlightCountKey = 'settings.ai.highlight_count';
const String _highlightModelKey = 'settings.ai.highlight_model';

/// 下载用的登录信息（cookie）来源：类型 + 浏览器 + cookies 文件。
const String _cookiesSourceKey = 'settings.download.cookies_source';
const String _cookiesBrowserKey = 'settings.download.cookies_browser';
const String _cookiesFileKey = 'settings.download.cookies_file';

/// 首次引导是否已完成。只看「有没有这个标记」，跳过也算完成。
const String _onboardingDoneKey = 'settings.onboarding.done';

/// 播放器观看偏好。
const String _videoFullscreenOnOpenKey = 'settings.video.fullscreen_on_open';
const String _queueAutoplayKey = 'settings.video.queue_autoplay';

/// 外部组件（yt-dlp / ffmpeg / ffprobe）的用户自定义路径。
/// 一个工具一个键，值为空串表示「没指定，按自动探测走」。
String _toolPathKey(String commandName) => 'settings.tool.$commandName.path';

/// 视频播放页的字幕行为设置。
enum VideoSubtitleDisplayMode { off, original, translation, bilingual }

class VideoSubtitleSettings {
  const VideoSubtitleSettings({
    this.subtitlesEnabled = false,
    this.translationEnabled = false,
    this.cacheEnabled = true,
    this.displayMode = VideoSubtitleDisplayMode.off,
  });

  final bool subtitlesEnabled;
  final bool translationEnabled;
  final bool cacheEnabled;
  final VideoSubtitleDisplayMode displayMode;
}

/// 硬字幕导出画质档位，映射到 ffmpeg 的 CRF、preset 与音频码率。
enum ExportQuality {
  high('高（画质优先）', 16, 'slow', '256k'),
  balanced('均衡（推荐）', 18, 'veryfast', '192k'),
  small('小体积', 23, 'veryfast', '128k');

  const ExportQuality(this.label, this.crf, this.preset, this.audioBitrate);

  final String label;
  final int crf;
  final String preset;
  final String audioBitrate;

  static ExportQuality fromName(String? name) => values.firstWhere(
    (ExportQuality value) => value.name == name,
    orElse: () => ExportQuality.balanced,
  );
}

/// 术语表累计学习过的视频上限（LRU，超出后忘掉最早的）。
const int kGlossaryLearnedVideosMax = 300;

/// 「AI 建议」一次挑几条的可选档位，对应 Vimpo 的数量档位。
const List<int> kHighlightCountChoices = <int>[3, 5, 8];

/// AI 找精彩片段的设置。
///
/// [model] 留空表示跟随翻译模型——多数人不想为挑片段再养一个模型。
class HighlightSettings {
  const HighlightSettings({this.count = 3, this.model = ''});

  /// 一次挑几条；只能是 [kHighlightCountChoices] 里的档位。
  final int count;

  /// 挑片段用的模型名；空串跟随翻译模型。
  final String model;

  /// 档位外的值一律收拢到最近的合法档位，损坏数据不至于让页面报错。
  static int clampCount(Object? value) {
    final int parsed = value is int
        ? value
        : value is String
        ? int.tryParse(value.trim()) ?? kHighlightCountChoices.first
        : kHighlightCountChoices.first;
    int best = kHighlightCountChoices.first;
    int bestDistance = 1 << 62;
    for (final int choice in kHighlightCountChoices) {
      final int distance = (parsed - choice).abs();
      if (distance < bestDistance) {
        best = choice;
        bestDistance = distance;
      }
    }
    return best;
  }
}

/// 播放器观看偏好。
///
/// 「打开视频时全屏」对应 Vimpo 设置里的「打开影片时全屏」：本地视频、链接或
/// 转写完成的视频一打开就进全屏，由播放器在媒体路径变化时执行。默认关，
/// 不替用户改观看习惯。影院模式只在播放页内即时切换，不作为偏好持久化。
class VideoViewingSettings {
  const VideoViewingSettings({this.fullscreenOnOpen = false});

  final bool fullscreenOnOpen;

  VideoViewingSettings copyWith({bool? fullscreenOnOpen}) =>
      VideoViewingSettings(
        fullscreenOnOpen: fullscreenOnOpen ?? this.fullscreenOnOpen,
      );
}

/// 文稿的停靠方式与上次自定义样式独立于逐片的字幕开关、顺序和偏移。
typedef ReaderPreferences = ({
  double? width,
  bool docked,
  SubtitleStyle? customStyle,
});

/// 最近项目最多保留的路径数，最新打开的项目排在最前面。
const int kMaxRecentProjects = 8;

/// 普通设置中最多保留的翻译服务预设数量。
const int kMaxTranslationProviderPresets = 12;

/// 可替换的普通设置存储，便于在没有平台 channel 的单测里验证持久化逻辑。
abstract interface class PreferenceStore {
  Future<String?> readString(String key);

  Future<bool?> readBool(String key);

  Future<int?> readInt(String key);

  Future<double?> readDouble(String key);

  Future<void> writeString(String key, String value);

  Future<void> writeBool(String key, bool value);

  Future<void> writeInt(String key, int value);

  Future<void> writeDouble(String key, double value);
}

/// 基于 shared_preferences 新异步 API 的跨平台实现。
class SharedPreferencesStore implements PreferenceStore {
  SharedPreferencesStore({SharedPreferencesAsync? preferences})
    : _preferences = preferences ?? SharedPreferencesAsync();

  final SharedPreferencesAsync _preferences;

  @override
  Future<String?> readString(String key) => _preferences.getString(key);

  @override
  Future<bool?> readBool(String key) => _preferences.getBool(key);

  @override
  Future<int?> readInt(String key) => _preferences.getInt(key);

  @override
  Future<double?> readDouble(String key) => _preferences.getDouble(key);

  @override
  Future<void> writeString(String key, String value) async {
    await _preferences.setString(key, value);
  }

  @override
  Future<void> writeBool(String key, bool value) async {
    await _preferences.setBool(key, value);
  }

  @override
  Future<void> writeInt(String key, int value) async {
    await _preferences.setInt(key, value);
  }

  @override
  Future<void> writeDouble(String key, double value) async {
    await _preferences.setDouble(key, value);
  }
}

/// 负责把普通设置和安全存储的密钥组合起来。
class AppSettingsRepository {
  AppSettingsRepository({
    PreferenceStore? preferences,
    TranslationSecrets? secrets,
    Future<Directory> Function()? androidSupportDirectory,
  }) : _preferences = preferences ?? SharedPreferencesStore(),
       _androidSupportDirectory = androidSupportDirectory ??
           (Platform.isAndroid ? getApplicationSupportDirectory : null),
       translationSecrets = secrets ?? TranslationSecrets();

  final PreferenceStore _preferences;
  final Future<Directory> Function()? _androidSupportDirectory;
  final TranslationSecrets translationSecrets;

  /// 读取持久化配置。损坏或越界的值回退到当前默认配置，不阻塞应用启动。
  Future<AsrConfig> loadConfig({AsrConfig? fallback}) async {
    final AsrConfig base = fallback ?? AsrConfig();
    final modelId = await _preferences.readString(_asrModelKey);
    final String? storedLanguage = await _preferences.readString(_languageKey);
    final bool? storedUseItn = await _preferences.readBool(_useItnKey);
    final int? storedThreads = await _preferences.readInt(_numThreadsKey);
    final double? storedPartial = await _preferences.readDouble(
      _partialIntervalKey,
    );
    final double? storedInputGain = await _preferences.readDouble(
      _inputGainDbKey,
    );
    final double? storedThreshold = await _preferences.readDouble(
      _vadThresholdKey,
    );
    final double? storedSilence = await _preferences.readDouble(
      _minSilenceDurationKey,
    );
    final double? storedSpeech = await _preferences.readDouble(
      _minSpeechDurationKey,
    );
    final double? storedMaxSpeech = await _preferences.readDouble(
      _maxSpeechDurationKey,
    );

    final String language =
        storedLanguage != null && kLanguages.contains(storedLanguage)
        ? storedLanguage
        : base.language;
    final int defaultThreads = base.numThreads.clamp(1, 16).toInt();
    final double defaultPartial = base.partialInterval
        .clamp(0.0, 3.0)
        .toDouble();
    final int numThreads = _validInt(storedThreads, min: 1, max: 16)
        ? storedThreads!
        : defaultThreads;
    final double partialInterval =
        _validDouble(storedPartial, min: 0.0, max: 3.0)
        ? storedPartial!
        : defaultPartial;
    final VadConfig baseVad = base.vad;
    final VadConfig vad = baseVad.copyWith(
      threshold: _validDouble(storedThreshold, min: 0.1, max: 0.9)
          ? storedThreshold
          : baseVad.threshold.clamp(0.1, 0.9).toDouble(),
      minSilenceDuration: _validDouble(storedSilence, min: 0.1, max: 1.5)
          ? storedSilence
          : baseVad.minSilenceDuration.clamp(0.1, 1.5).toDouble(),
      minSpeechDuration: _validDouble(storedSpeech, min: 0.0, max: 10.0)
          ? storedSpeech
          : baseVad.minSpeechDuration,
      maxSpeechDuration: _validDouble(storedMaxSpeech, min: 0.1, max: 120.0)
          ? storedMaxSpeech
          : baseVad.maxSpeechDuration,
    );
    return base.copyWith(
      modelId: kAsrModelOptions.any((m) => m.id == modelId)
          ? modelId
          : base.modelId,
      language: language,
      useItn: storedUseItn ?? base.useItn,
      numThreads: numThreads,
      partialInterval: partialInterval,
      inputGainDb: _validDouble(storedInputGain, min: 0, max: 12)
          ? storedInputGain
          : base.inputGainDb,
      vad: vad,
    );
  }

  /// 持久化普通设置；API Key 由 [translationSecrets] 单独处理。
  Future<void> saveConfig(AsrConfig config) async {
    await _preferences.writeString(_asrModelKey, config.modelId);
    await _preferences.writeString(_languageKey, config.language);
    await _preferences.writeBool(_useItnKey, config.useItn);
    await _preferences.writeInt(_numThreadsKey, config.numThreads);
    await _preferences.writeDouble(_partialIntervalKey, config.partialInterval);
    await _preferences.writeDouble(_inputGainDbKey, config.inputGainDb);
    await _preferences.writeDouble(_vadThresholdKey, config.vad.threshold);
    await _preferences.writeDouble(
      _minSilenceDurationKey,
      config.vad.minSilenceDuration,
    );
    await _preferences.writeDouble(
      _minSpeechDurationKey,
      config.vad.minSpeechDuration,
    );
    await _preferences.writeDouble(
      _maxSpeechDurationKey,
      config.vad.maxSpeechDuration,
    );
  }

  /// 读取离线模式。离线模式只影响自动准备模型，不影响设置页的显式下载按钮。
  Future<bool> loadOfflineMode() async =>
      await _preferences.readBool(_offlineModeKey) ?? false;

  Future<void> saveOfflineMode(bool enabled) =>
      _preferences.writeBool(_offlineModeKey, enabled);

  Future<bool> loadQueueAutoplay() async =>
      await _preferences.readBool(_queueAutoplayKey) ?? false;

  Future<void> saveQueueAutoplay(bool enabled) =>
      _preferences.writeBool(_queueAutoplayKey, enabled);

  Future<ReaderPreferences?> loadReaderPreferences() async {
    final raw = await _preferences.readString(_readerPrefsKey);
    if (raw == null) return null;
    try {
      final data = jsonDecode(raw) as Map<String, dynamic>;
      final width = data['width'];
      return (
        width: width is num && width.isFinite
            ? width.toDouble().clamp(260.0, 540.0)
            : null,
        docked: data['docked'] != false,
        customStyle: data['custom'] is Map
            ? SubtitleStyle.fromJson(data['custom'])
            : null,
      );
    } on Object {
      return null;
    }
  }

  Future<void> saveReaderPreferences(ReaderPreferences value) =>
      _preferences.writeString(
        _readerPrefsKey,
        jsonEncode({
          'width': ?value.width,
          'docked': value.docked,
          'custom': ?value.customStyle?.toJson(),
        }),
      );

  /// 读取视频页字幕样式；损坏或越界数据回退到默认样式。
  Future<SubtitleStyle> loadSubtitleStyle({SubtitleStyle? fallback}) async {
    final SubtitleStyle base = fallback ?? const SubtitleStyle();
    final String? raw = await _preferences.readString(_subtitleStyleKey);
    if (raw == null || raw.trim().isEmpty) return base;
    try {
      return SubtitleStyle.fromJson(jsonDecode(raw));
    } on Object {
      return base;
    }
  }

  /// 保存视频页字幕样式，不写入 API Key 或媒体内容。
  Future<void> saveSubtitleStyle(SubtitleStyle style) async {
    final double? secondaryFontSize = style.secondaryFontSize;
    final int? secondaryTextColor = style.secondaryTextColor;
    if (style.fontSize < 12.0 ||
        !style.fontSize.isFinite ||
        style.fontSize > 48.0 ||
        (secondaryFontSize != null &&
            (!secondaryFontSize.isFinite ||
                secondaryFontSize < 12.0 ||
                secondaryFontSize > 48.0)) ||
        style.textColor < 0 ||
        style.textColor > 0xFFFFFFFF ||
        (secondaryTextColor != null &&
            (secondaryTextColor < 0 || secondaryTextColor > 0xFFFFFFFF)) ||
        style.backgroundColor < 0 ||
        style.backgroundColor > 0xFFFFFFFF) {
      throw ArgumentError.value(style, 'style', '字幕样式包含无效值');
    }
    await _preferences.writeString(
      _subtitleStyleKey,
      jsonEncode(style.toJson()),
    );
  }

  Future<VideoSubtitleSettings> loadVideoSubtitleSettings({
    VideoSubtitleSettings fallback = const VideoSubtitleSettings(),
  }) async {
    final bool subtitlesEnabled =
        await _preferences.readBool(_videoSubtitlesEnabledKey) ??
        fallback.subtitlesEnabled;
    final bool translationEnabled =
        await _preferences.readBool(_videoTranslationEnabledKey) ??
        fallback.translationEnabled;
    final String? savedMode = await _preferences.readString(
      _videoSubtitleDisplayModeKey,
    );
    final VideoSubtitleDisplayMode displayMode =
        VideoSubtitleDisplayMode.values
            .where((VideoSubtitleDisplayMode mode) => mode.name == savedMode)
            .firstOrNull ??
        (!subtitlesEnabled
            ? VideoSubtitleDisplayMode.off
            : translationEnabled
            ? VideoSubtitleDisplayMode.bilingual
            : fallback.displayMode);
    return VideoSubtitleSettings(
      subtitlesEnabled: displayMode != VideoSubtitleDisplayMode.off,
      translationEnabled: translationEnabled,
      cacheEnabled:
          await _preferences.readBool(_videoSubtitleCacheEnabledKey) ??
          fallback.cacheEnabled,
      displayMode: displayMode,
    );
  }

  Future<void> saveVideoSubtitleSettings(VideoSubtitleSettings settings) async {
    final VideoSubtitleDisplayMode displayMode = !settings.subtitlesEnabled
        ? VideoSubtitleDisplayMode.off
        : settings.displayMode == VideoSubtitleDisplayMode.off
        ? VideoSubtitleDisplayMode.original
        : settings.displayMode;
    await _preferences.writeBool(
      _videoSubtitlesEnabledKey,
      displayMode != VideoSubtitleDisplayMode.off,
    );
    await _preferences.writeBool(
      _videoTranslationEnabledKey,
      settings.translationEnabled,
    );
    await _preferences.writeBool(
      _videoSubtitleCacheEnabledKey,
      settings.cacheEnabled,
    );
    await _preferences.writeString(
      _videoSubtitleDisplayModeKey,
      displayMode.name,
    );
  }

  /// 读取最近打开或保存的项目路径。偏好损坏时返回空列表，不阻塞启动。
  Future<List<String>> loadRecentProjects() async {
    final String? raw = await _preferences.readString(_recentProjectsKey);
    if (raw == null || raw.trim().isEmpty) return <String>[];
    try {
      return _sanitizeRecentProjects(jsonDecode(raw));
    } on Object {
      return <String>[];
    }
  }

  /// 记住项目路径并移到列表首位；返回写入后的完整列表。
  Future<List<String>> rememberRecentProject(String path) async {
    final String normalized = path.trim();
    if (normalized.isEmpty) return loadRecentProjects();
    final List<String> current = await loadRecentProjects();
    final List<String> updated = <String>[
      normalized,
      ...current.where((String value) => value != normalized),
    ].take(kMaxRecentProjects).toList(growable: false);
    await _preferences.writeString(_recentProjectsKey, jsonEncode(updated));
    return updated;
  }

  /// 从最近项目中移除路径；返回写入后的完整列表。
  Future<List<String>> forgetRecentProject(String path) async {
    final String normalized = path.trim();
    final List<String> current = await loadRecentProjects();
    final List<String> updated = current
        .where((String value) => value != normalized)
        .toList(growable: false);
    if (updated.length != current.length) {
      await _preferences.writeString(_recentProjectsKey, jsonEncode(updated));
    }
    return updated;
  }
  Future<ThemeMode> loadThemeMode() async {
    final String? raw = await _preferences.readString(_themeModeKey);
    return switch (raw) {
      'light' => ThemeMode.light,
      'system' => ThemeMode.system,
      _ => ThemeMode.dark,
    };
  }

  Future<void> saveThemeMode(ThemeMode mode) async {
    final String raw = switch (mode) {
      ThemeMode.light => 'light',
      ThemeMode.system => 'system',
      ThemeMode.dark => 'dark',
    };
    await _preferences.writeString(_themeModeKey, raw);
  }

  Future<AppThemeAccent> loadThemeAccent() async {
    final String? raw = await _preferences.readString(_themeAccentKey);
    return AppThemeAccent.fromName(raw);
  }

  Future<Map<String, WatchEntry>> loadWatchHistory() async =>
      WatchEntry.decode(await _preferences.readString('library.watch.v1'));

  Future<void> saveWatchHistory(Map<String, WatchEntry> entries) =>
      _preferences.writeString('library.watch.v1', jsonEncode(entries));

  Future<bool> loadDirectThumbnails() async =>
      await _preferences.readBool('library.directThumbnails') ?? true;

  Future<void> saveDirectThumbnails(bool show) =>
      _preferences.writeBool('library.directThumbnails', show);

  /// 合并前单独保留两个旧键的原始状态，不向共享资料库写入本机观看信息。
  Future<void> backupWatchEntries(Map<String, WatchEntry> entries) async {
    final json = jsonEncode(entries);
    final key = 'library.watch.beforeLink.v1.${LibraryItem.newId(json)}';
    if (await _preferences.readString(key) == null) {
      await _preferences.writeString(key, json);
    }
  }

  // 按本机路径隔离，不在视频目录写文件，也不随历史记录的淘汰而丢失。
  String _directClipKey(String path) {
    if (path.trim().isEmpty || isNetworkMediaSource(path)) {
      throw ArgumentError('片段标记需要本地文件');
    }
    return 'library.directClips.v1.${LibraryItem.newId(p.normalize(p.absolute(path)))}';
  }

  Future<List<LibraryClip>> loadDirectClips(String path) async {
    final raw = await _preferences.readString(_directClipKey(path));
    if (raw == null) return const [];
    final decoded = jsonDecode(raw);
    if (decoded is! List) throw const FormatException('本地片段列表格式错误');
    return decoded.map<LibraryClip>((entry) {
      if (entry is! Map || entry['start'] is! num || entry['end'] is! num) {
        throw const FormatException('本地片段缺少时间');
      }
      final clip = LibraryClip.fromJson(entry);
      if (clip.start.isNegative || clip.end <= clip.start) {
        throw const FormatException('本地片段时间无效');
      }
      return clip;
    }).toList(growable: false);
  }

  /// 调用方串行追加。先读出完整列表，旧数据无法解析时不覆盖。
  Future<void> appendDirectClip(String path, LibraryClip clip) async {
    if (clip.start.isNegative || clip.end.inMilliseconds <= clip.start.inMilliseconds) {
      throw const FormatException('本地片段时间无效');
    }
    final saved = await loadDirectClips(path);
    await _preferences.writeString(_directClipKey(path), jsonEncode([...saved, clip]));
  }

  /// 已确认找回原文件后复制标记。更换路径不删除旧记录，也不合并无关片段。
  Future<void> copyDirectClips(
    String oldPath,
    String newPath, {
    bool checkOnly = false,
  }) async {
    final clips = await loadDirectClips(oldPath);
    if (clips.isEmpty) return;
    final target = await loadDirectClips(newPath);
    if (target.isNotEmpty) {
      if (jsonEncode(target) == jsonEncode(clips)) return;
      throw StateError('所选文件已有其他片段，请检查文件');
    }
    if (!checkOnly) {
      await _preferences.writeString(
        _directClipKey(newPath),
        jsonEncode(clips),
      );
    }
  }

  Future<void> saveThemeAccent(AppThemeAccent accent) async {
    await _preferences.writeString(_themeAccentKey, accent.name);
  }
  Future<String> loadLibraryPath() async {
    try {
      final path = (await _preferences.readString(_libraryPathKey))?.trim();
      if (path != null && path.isNotEmpty) {
        // 早期 Android 安装把当前工作目录 / 当作用户目录。
        if (_androidSupportDirectory == null ||
            !const {'/影视库.vimpo', '/Movies/影视库.vimpo'}.contains(path)) {
          return path;
        }
      }
    } catch (_) {}
    return resolveDefaultLibraryPath();
  }

  Future<String> resolveDefaultLibraryPath() async {
    final directory = _androidSupportDirectory;
    if (directory == null) return defaultLibraryPath();
    return p.join((await directory()).path, '影视库.vimpo');
  }

  /// 桌面端未设置过资料库时，使用用户影片目录下的「影视库.vimpo」。
  ///
  /// 不能写死开发机的外置盘路径——别的机器上既不存在也不可写。
  /// Windows 没有 `HOME`，退回 `USERPROFILE`；两者都没有时用当前工作目录。
  static String defaultLibraryPath() {
    final Map<String, String> env = Platform.environment;
    final String home = env['HOME'] ?? env['USERPROFILE'] ?? '';
    if (home.isNotEmpty) {
      return p.join(home, 'Movies', '影视库.vimpo');
    }
    return p.join(Directory.current.path, '影视库.vimpo');
  }

  Future<void> saveLibraryPath(String path) async {
    await _preferences.writeString(_libraryPathKey, path.trim());
  }



  /// 供其它模块复用同一个偏好存储（例如资料库的「最近打开」列表）。
  PreferenceStore get preferences => _preferences;

  /// 更新清单地址。为空表示用内置默认地址（本仓库的 GitHub Releases）。
  Future<String> loadUpdateManifestUrl() async =>
      (await _preferences.readString(_updateManifestKey) ?? '').trim();

  Future<void> saveUpdateManifestUrl(String url) =>
      _preferences.writeString(_updateManifestKey, url.trim());

  /// 自动检查更新，默认开启。
  Future<bool> loadAutoCheckUpdate() async =>
      await _preferences.readBool(_autoCheckUpdateKey) ?? true;

  Future<void> saveAutoCheckUpdate(bool enabled) =>
      _preferences.writeBool(_autoCheckUpdateKey, enabled);

  /// 读取某个组件的自定义路径；没指定时返回空串。
  Future<String> loadToolPath(String commandName) async =>
      (await _preferences.readString(_toolPathKey(commandName)) ?? '').trim();

  /// 保存某个组件的自定义路径。传空串等于「恢复自动探测」。
  Future<void> saveToolPath(String commandName, String path) =>
      _preferences.writeString(_toolPathKey(commandName), path.trim());

  /// 读取播放器观看偏好（打开视频时全屏）。
  Future<VideoViewingSettings> loadVideoViewingSettings() async =>
      VideoViewingSettings(
        fullscreenOnOpen:
            await _preferences.readBool(_videoFullscreenOnOpenKey) ?? false,
      );

  /// 保存播放器观看偏好。
  Future<void> saveVideoViewingSettings(VideoViewingSettings settings) async {
    await _preferences.writeBool(
      _videoFullscreenOnOpenKey,
      settings.fullscreenOnOpen,
    );
  }

  /// 读取导出水印设置；没配过或数据坏了都是「关闭」。
  Future<WatermarkSettings> loadWatermarkSettings() async {
    final String? raw = await _preferences.readString(_watermarkKey);
    if (raw == null || raw.trim().isEmpty) return const WatermarkSettings();
    try {
      return WatermarkSettings.fromJson(jsonDecode(raw));
    } on FormatException {
      return const WatermarkSettings();
    }
  }

  Future<void> saveWatermarkSettings(WatermarkSettings settings) async {
    await _preferences.writeString(
      _watermarkKey,
      jsonEncode(settings.toJson()),
    );
  }

  /// 读取界面语言；没配过时跟随系统。
  Future<UiLanguage> loadUiLanguage() async =>
      UiLanguage.parse(await _preferences.readString(_uiLanguageKey));

  Future<void> saveUiLanguage(UiLanguage language) async {
    await _preferences.writeString(_uiLanguageKey, language.wireName);
  }

  /// 读取 AI 建议（找精彩片段）的设置。
  Future<HighlightSettings> loadHighlightSettings() async {
    final int? count = await _preferences.readInt(_highlightCountKey);
    final String? model = await _preferences.readString(_highlightModelKey);
    return HighlightSettings(
      count: HighlightSettings.clampCount(count),
      model: model?.trim() ?? '',
    );
  }

  /// 保存 AI 建议的设置。
  Future<void> saveHighlightSettings(HighlightSettings settings) async {
    await _preferences.writeInt(
      _highlightCountKey,
      HighlightSettings.clampCount(settings.count),
    );
    await _preferences.writeString(_highlightModelKey, settings.model.trim());
  }

  /// 术语表自动学习开关。没写过 = 开启（默认让术语表越用越厚）。
  Future<bool> loadAutoGlossary() async =>
      await _preferences.readBool(_autoGlossaryKey) ?? true;

  Future<void> saveAutoGlossary(bool enabled) async {
    await _preferences.writeBool(_autoGlossaryKey, enabled);
  }

  /// 已经学习过术语的视频路径（最新的在末尾）。同一视频只学一次，
  /// 避免每次翻译都烧一遍 token。
  Future<List<String>> loadGlossaryLearnedVideos() async {
    final String? raw = await _preferences.readString(
      _glossaryLearnedVideosKey,
    );
    if (raw == null || raw.isEmpty) return <String>[];
    return raw
        .split('\n')
        .map((String line) => line.trim())
        .where((String line) => line.isNotEmpty)
        .toList(growable: false);
  }

  /// 保存学习过的视频列表；超出 [kGlossaryLearnedVideosMax] 时丢掉最早的。
  Future<void> saveGlossaryLearnedVideos(List<String> paths) async {
    final List<String> tail = paths.length > kGlossaryLearnedVideosMax
        ? paths.sublist(paths.length - kGlossaryLearnedVideosMax)
        : paths;
    await _preferences.writeString(_glossaryLearnedVideosKey, tail.join('\n'));
  }

  /// 首次引导是否已完成。没写过标记 = 未完成（首次启动）。
  Future<bool> loadOnboardingDone() async =>
      await _preferences.readBool(_onboardingDoneKey) ?? false;

  /// 标记首次引导完成（包括「跳过」——跳过只是不想看引导，不是没看过）。
  Future<void> saveOnboardingDone() async {
    await _preferences.writeBool(_onboardingDoneKey, true);
  }

  /// 读取下载用的登录信息来源。
  ///
  /// 只持久化与登录相关的三项：画质、字幕、输出目录这类「这一批怎么下」
  /// 的选择每次进页面重选，不该跨会话保留。
  Future<DownloadCookieOptions> loadDownloadCookieOptions() async {
    final String? source = await _preferences.readString(_cookiesSourceKey);
    final String? browser = await _preferences.readString(_cookiesBrowserKey);
    final String? file = await _preferences.readString(_cookiesFileKey);
    return DownloadCookieOptions(
      source: CookiesSource.values.firstWhere(
        (CookiesSource value) => value.name == source?.trim(),
        orElse: () => CookiesSource.none,
      ),
      browser: BrowserKind.tryParse(browser),
      file: file?.trim().isNotEmpty == true ? file!.trim() : null,
    );
  }

  /// 保存下载用的登录信息来源。
  Future<void> saveDownloadCookieOptions(DownloadCookieOptions options) async {
    await _preferences.writeString(_cookiesSourceKey, options.source.name);
    await _preferences.writeString(
      _cookiesBrowserKey,
      options.browser?.label ?? '',
    );
    await _preferences.writeString(_cookiesFileKey, options.file ?? '');
  }

  /// 导出画质档位，默认均衡。
  Future<ExportQuality> loadExportQuality() async =>
      ExportQuality.fromName(await _preferences.readString(_exportQualityKey));

  Future<void> saveExportQuality(ExportQuality quality) =>
      _preferences.writeString(_exportQualityKey, quality.name);

  /// 智能断句开关：识别出的长句按停顿与语义切短后再翻译。
  Future<bool> loadSmartBreaks() async =>
      await _preferences.readBool(_smartBreaksKey) ?? false;

  Future<void> saveSmartBreaks(bool enabled) =>
      _preferences.writeBool(_smartBreaksKey, enabled);

  /// 读取第三方翻译 API 的普通配置；API Key 仍由 [translationSecrets] 单独读取。
  Future<TranslationApiSettings> loadTranslationApiSettings({
    TranslationApiSettings? fallback,
  }) async {
    final TranslationApiSettings base =
        fallback ?? const TranslationApiSettings();
    final String? endpoint = await _preferences.readString(
      _translationEndpointKey,
    );
    final String? model = await _preferences.readString(_translationModelKey);
    final String? targetLanguage = await _preferences.readString(
      _translationTargetLanguageKey,
    );
    final String? glossary = await _preferences.readString(
      _translationGlossaryKey,
    );
    final int? windowSize = await _preferences.readInt(_translationContextWindowKey);
    final String? prompt = await _preferences.readString(_translationCustomPromptKey);
    final String? reasoningEffort = await _preferences.readString(
      _translationReasoningEffortKey,
    );
    final int? maxConcurrency = await _preferences.readInt(
      _translationMaxConcurrencyKey,
    );
    final String? promptTemplate = await _preferences.readString(
      _translationPromptTemplateKey,
    );
    // 自定义请求头与 API Key 同级，放在安全存储里；读不到就当没有配置。
    final String customHeaders =
        await translationSecrets.readCustomHeaders() ?? '';
    return TranslationApiSettings(
      endpoint: endpoint?.trim().isNotEmpty == true
          ? endpoint!.trim()
          : base.endpoint,
      model: model?.trim().isNotEmpty == true ? model!.trim() : base.model,
      targetLanguage: targetLanguage?.trim().isNotEmpty == true
          ? targetLanguage!.trim()
          : base.targetLanguage,
      glossary: glossary != null ? glossary.trim() : base.glossary,
      contextWindowSize: windowSize ?? base.contextWindowSize,
      customPrompt: prompt != null ? prompt.trim() : base.customPrompt,
      reasoningEffort: TranslationReasoningEffort.fromName(
        reasoningEffort?.trim().isNotEmpty == true
            ? reasoningEffort!.trim()
            : null,
      ),
      maxConcurrency: clampTranslationConcurrency(
        maxConcurrency ?? base.maxConcurrency,
      ),
      customHeaders: customHeaders.trim().isNotEmpty
          ? customHeaders.trim()
          : base.customHeaders,
      promptTemplate: promptTemplate != null
          ? promptTemplate.trim()
          : base.promptTemplate,
    );
  }

  /// 播放器只改目标语言，不读写服务密钥、自定义请求头等其它偏好。
  Future<void> saveTranslationTargetLanguage(String value) {
    if (value.trim().isEmpty) throw ArgumentError.value(value, 'targetLanguage');
    return _preferences.writeString(_translationTargetLanguageKey, value.trim());
  }

  /// 持久化第三方翻译 API 的普通配置，不保存 API Key。
  Future<void> saveTranslationApiSettings(
    TranslationApiSettings settings,
  ) async {
    final TranslationApiSettings normalized = _normalizeTranslationSettings(
      settings,
    );
    await _writeTranslationApiSettings(normalized);
    await translationSecrets.saveCustomHeaders(normalized.customHeaders);
  }

  /// 读取用户保存的翻译服务预设。单个损坏条目不会阻塞其他设置加载。
  Future<List<TranslationProviderPreset>>
  loadTranslationProviderPresets() async {
    final String? raw = await _preferences.readString(
      _translationProviderPresetsKey,
    );
    if (raw == null || raw.trim().isEmpty) return <TranslationProviderPreset>[];
    try {
      final Object? decoded = jsonDecode(raw);
      if (decoded is! List) return <TranslationProviderPreset>[];
      final Set<String> seenIds = <String>{};
      final Set<String> seenNames = <String>{};
      final List<TranslationProviderPreset> presets =
          <TranslationProviderPreset>[];
      for (final Object? item in decoded) {
        try {
          final TranslationProviderPreset preset =
              TranslationProviderPreset.fromJson(item);
          if (!seenIds.add(preset.id) || !seenNames.add(preset.name)) continue;
          presets.add(preset);
          if (presets.length == kMaxTranslationProviderPresets) break;
        } on Object {
          // 跳过损坏条目，保留同一列表中的其他预设。
        }
      }
      return presets;
    } on Object {
      return <TranslationProviderPreset>[];
    }
  }

  /// 新增或按名称更新翻译服务预设；API Key 不会写入预设。
  Future<List<TranslationProviderPreset>> saveTranslationProviderPreset({
    required String name,
    required TranslationApiSettings settings,
    String? id,
  }) async {
    final String normalizedName = name.trim();
    if (normalizedName.isEmpty) {
      throw ArgumentError.value(name, 'name', '预设名称不能为空');
    }
    final TranslationApiSettings normalized = _normalizeTranslationSettings(
      settings,
    );
    final List<TranslationProviderPreset> current =
        await loadTranslationProviderPresets();
    final int sameName = current.indexWhere(
      (TranslationProviderPreset preset) => preset.name == normalizedName,
    );
    final int sameId = id == null
        ? -1
        : current.indexWhere(
            (TranslationProviderPreset preset) => preset.id == id,
          );
    final int existing = sameName >= 0 ? sameName : sameId;
    final String presetId = existing >= 0
        ? current[existing].id
        : (id?.trim().isNotEmpty == true
              ? id!.trim()
              : 'preset-${DateTime.now().microsecondsSinceEpoch}');
    final TranslationProviderPreset preset = TranslationProviderPreset(
      id: presetId,
      name: normalizedName,
      settings: normalized,
    );
    final List<TranslationProviderPreset> updated = <TranslationProviderPreset>[
      preset,
      ...current.where(
        (TranslationProviderPreset value) =>
            value.id != presetId && value.name != normalizedName,
      ),
    ].take(kMaxTranslationProviderPresets).toList(growable: false);
    await _writeTranslationProviderPresets(updated);
    return updated;
  }

  /// 删除指定翻译服务预设；未知 id 按幂等操作处理。
  Future<List<TranslationProviderPreset>> deleteTranslationProviderPreset(
    String id,
  ) async {
    final String normalizedId = id.trim();
    final List<TranslationProviderPreset> current =
        await loadTranslationProviderPresets();
    final List<TranslationProviderPreset> updated = current
        .where((TranslationProviderPreset preset) => preset.id != normalizedId)
        .toList(growable: false);
    if (updated.length != current.length) {
      await _writeTranslationProviderPresets(updated);
    }
    return updated;
  }

  TranslationApiSettings _normalizeTranslationSettings(
    TranslationApiSettings settings,
  ) {
    final String endpoint = settings.endpoint.trim();
    final String model = settings.model.trim();
    final String targetLanguage = settings.targetLanguage.trim();
    final String glossary = settings.glossary.trim();
    if (endpoint.isEmpty) {
      throw ArgumentError.value(settings.endpoint, 'endpoint', 'API 地址不能为空');
    }
    if (model.isEmpty) {
      throw ArgumentError.value(settings.model, 'model', '模型名不能为空');
    }
    if (targetLanguage.isEmpty) {
      throw ArgumentError.value(
        settings.targetLanguage,
        'targetLanguage',
        '目标语言不能为空',
      );
    }
    parseTranslationGlossary(glossary);
    parseTranslationCustomHeaders(settings.customHeaders);
    return TranslationApiSettings(
      endpoint: endpoint,
      model: model,
      targetLanguage: targetLanguage,
      glossary: glossary,
      contextWindowSize: settings.contextWindowSize.clamp(0, 30),
      customPrompt: settings.customPrompt.trim(),
      reasoningEffort: settings.reasoningEffort,
      maxConcurrency: clampTranslationConcurrency(settings.maxConcurrency),
      customHeaders: settings.customHeaders.trim(),
      promptTemplate: settings.promptTemplate.trim(),
    );
  }

  Future<void> _writeTranslationApiSettings(
    TranslationApiSettings settings,
  ) async {
    await _preferences.writeString(_translationEndpointKey, settings.endpoint);
    await _preferences.writeString(_translationModelKey, settings.model);
    await _preferences.writeString(
      _translationTargetLanguageKey,
      settings.targetLanguage,
    );
    await _preferences.writeString(_translationGlossaryKey, settings.glossary);
    await _preferences.writeString(
      _translationReasoningEffortKey,
      settings.reasoningEffort.name,
    );
    await _preferences.writeInt(
      _translationMaxConcurrencyKey,
      settings.maxConcurrency,
    );
    await _preferences.writeString(
      _translationPromptTemplateKey,
      settings.promptTemplate,
    );
    await _preferences.writeInt(_translationContextWindowKey, settings.contextWindowSize);
    await _preferences.writeString(_translationCustomPromptKey, settings.customPrompt);
  }

  Future<void> _writeTranslationProviderPresets(
    List<TranslationProviderPreset> presets,
  ) async {
    await _preferences.writeString(
      _translationProviderPresetsKey,
      jsonEncode(
        presets
            .map((TranslationProviderPreset preset) => preset.toJson())
            .toList(growable: false),
      ),
    );
  }
}

bool _validInt(int? value, {required int min, required int max}) =>
    value != null && value >= min && value <= max;

bool _validDouble(double? value, {required double min, required double max}) =>
    value != null && value.isFinite && value >= min && value <= max;

List<String> _sanitizeRecentProjects(Object? value) {
  if (value is! List) return <String>[];
  final Set<String> seen = <String>{};
  final List<String> paths = <String>[];
  for (final Object? item in value) {
    if (item is! String) continue;
    final String path = item.trim();
    if (path.isEmpty || !seen.add(path)) continue;
    paths.add(path);
    if (paths.length == kMaxRecentProjects) break;
  }
  return paths;
}
