import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vsasr_app/src/library/watch_history.dart';
import 'package:vsasr_app/src/library/media_library_item.dart';
import 'package:vsasr_app/src/asr/asr_config.dart';
import 'package:vsasr_app/src/settings/app_settings.dart';
import 'package:vsasr_app/src/settings/translation_secrets.dart';
import 'package:vsasr_app/src/subtitles/subtitle_style.dart';
import 'package:vsasr_app/src/translation/api_provider.dart';
import 'package:flutter/material.dart';
import 'package:vsasr_app/src/ui/theme/studio_theme.dart';

void main() {
  test('播放列表默认单项播放，连播偏好与打开时全屏分开保存', () async {
    final prefs = _FakePreferenceStore();
    final settings = AppSettingsRepository(preferences: prefs);
    expect(await settings.loadQueueAutoplay(), isFalse);
    await settings.saveQueueAutoplay(true);
    await settings.saveVideoViewingSettings(
      const VideoViewingSettings(fullscreenOnOpen: true),
    );
    final reopened = AppSettingsRepository(preferences: prefs);
    expect(await reopened.loadQueueAutoplay(), isTrue);
    await reopened.saveQueueAutoplay(false);
    expect(await settings.loadQueueAutoplay(), isFalse);
    expect(
      (await settings.loadVideoViewingSettings()).fullscreenOnOpen,
      isTrue,
    );
  });

  test('直接打开的文件重新定位后保留片段，重复操作不重复添加，冲突不覆盖', () async {
    final settings = AppSettingsRepository(preferences: _FakePreferenceStore());
    const clip = LibraryClip(
      start: Duration(seconds: 1),
      end: Duration(seconds: 2),
    );
    const oldPath = '/a/影片.mp4';
    const newPath = '/b/影片.mp4';
    await settings.appendDirectClip(oldPath, clip);
    await settings.copyDirectClips(oldPath, newPath, checkOnly: true);
    expect(await settings.loadDirectClips(newPath), isEmpty);
    await settings.copyDirectClips(oldPath, newPath);
    await settings.copyDirectClips(oldPath, newPath);
    expect((await settings.loadDirectClips(newPath)).single.end, clip.end);
    await settings.appendDirectClip(newPath, clip);
    await expectLater(
      settings.copyDirectClips(oldPath, newPath),
      throwsStateError,
    );
    expect(await settings.loadDirectClips(oldPath), hasLength(1));
    expect(await settings.loadDirectClips(newPath), hasLength(2));
  });

  test('同名文件的本地片段按路径隔离，恢复精度到毫秒，损坏的存档不会被覆盖', () async {
    final prefs = _FakePreferenceStore();
    final settings = AppSettingsRepository(preferences: prefs);
    const clip = LibraryClip(
      start: Duration(milliseconds: 1234),
      end: Duration(milliseconds: 9876),
      label: '精彩瞬间',
    );
    const path = '/video/A/同名.mp4';
    await settings.appendDirectClip(path, clip);
    final reopened = AppSettingsRepository(preferences: prefs);
    final saved = (await reopened.loadDirectClips('/video/A/./同名.mp4')).single;
    expect(saved.start, clip.start);
    expect(saved.end, clip.end);
    expect(saved.label, clip.label);
    expect(await reopened.loadDirectClips('/video/B/同名.mp4'), isEmpty);
    expect(await reopened.loadWatchHistory(), isEmpty);
    await expectLater(
      reopened.appendDirectClip('https://example.invalid/stream.mp4', clip),
      throwsArgumentError,
    );
    final key = prefs.strings.keys.single;
    expect(key, isNot(contains(path)));
    for (final corrupt in ['{', '[{"end":2}]', '[{"start":4,"end":2}]']) {
      prefs.strings[key] = corrupt;
      await expectLater(reopened.appendDirectClip(path, clip), throwsFormatException);
      expect(prefs.strings[key], corrupt);
    }
  });

  test('本机观看记录保留进度与收藏，片尾和刚开始的影片不续播', () async {
    final prefs = _FakePreferenceStore();
    final settings = AppSettingsRepository(preferences: prefs);
    const entry = WatchEntry(
      duration: Duration(seconds: 100),
      position: Duration(milliseconds: 15900),
      playedAt: 20,
      direct: true,
    );
    await settings.saveWatchHistory({'movie': entry.toggleFavorite()});
    final restored = await AppSettingsRepository(preferences: prefs).loadWatchHistory();
    expect(restored['movie']!.favorite, isTrue);
    expect(restored['movie']!.toggleFavorite().position, entry.position);
    expect(restored['movie']!.resumable, isTrue);
    for (final seconds in [0, 1, 98, 100]) {
      expect(WatchEntry(duration: entry.duration, position: Duration(seconds: seconds),
          playedAt: 10).resumable, isFalse);
    }
    expect(WatchEntry.decode('broken'), isEmpty);
  });

  test('缺失或无效增益回退，支持旧偏好设置', () async {
    final _FakePreferenceStore preferences = _FakePreferenceStore();
    final AppSettingsRepository repository = AppSettingsRepository(
      preferences: preferences,
    );
    expect((await repository.loadConfig()).inputGainDb, 0);
    for (final double value in <double>[-1, 13, double.nan, double.infinity]) {
      preferences.doubles['settings.asr.input_gain_db'] = value;
      expect((await repository.loadConfig()).inputGainDb, 0);
      expect(
        (await repository.loadConfig(fallback: AsrConfig(inputGainDb: 3)))
            .inputGainDb,
        3,
      );
    }
  });

  test('未设置资料库路径时回退到用户影片目录，而不是开发机外置盘', () async {
    final _FakePreferenceStore preferences = _FakePreferenceStore();
    final AppSettingsRepository repository = AppSettingsRepository(
      preferences: preferences,
    );
    final String path = await repository.loadLibraryPath();
    expect(path, AppSettingsRepository.defaultLibraryPath());
    expect(path, endsWith('影视库.vimpo'));
    expect(path, isNot(contains('/Volumes/EAGET')));

    await repository.saveLibraryPath('  /tmp/my-lib.vlib  ');
    expect(await repository.loadLibraryPath(), '/tmp/my-lib.vlib');
  });

  test('Android 首次安装与旧版只读默认路径都改用应用文件目录，保留自定义库', () async {
    final prefs = _FakePreferenceStore();
    final directory = Directory.systemTemp.createTempSync('android-files-');
    addTearDown(() => directory.deleteSync(recursive: true));
    final repository = AppSettingsRepository(
      preferences: prefs,
      androidSupportDirectory: () async => directory,
    );
    final expected = '${directory.path}${Platform.pathSeparator}影视库.vimpo';
    expect(await repository.resolveDefaultLibraryPath(), expected);
    expect(await repository.loadLibraryPath(), expected);
    for (final path in ['/影视库.vimpo', '/Movies/影视库.vimpo']) {
      await repository.saveLibraryPath(path);
      expect(await repository.loadLibraryPath(), expected);
      expect(await AppSettingsRepository(preferences: prefs).loadLibraryPath(), path);
    }
    const custom = '/storage/0123-4567/我的影片.vimpo';
    await repository.saveLibraryPath(custom);
    expect(await repository.loadLibraryPath(), custom);
  });

  test('普通识别设置可以保存并在下一次加载时恢复', () async {
    final _FakePreferenceStore preferences = _FakePreferenceStore();
    final AppSettingsRepository repository = AppSettingsRepository(
      preferences: preferences,
    );
    final AsrConfig saved = AsrConfig(
      modelId: 'whisper-tiny',
      language: 'ja',
      useItn: false,
      numThreads: 8,
      partialInterval: 1.2,
      inputGainDb: 6,
      vad: const VadConfig(
        threshold: 0.7,
        minSilenceDuration: 0.8,
        minSpeechDuration: 0.3,
        maxSpeechDuration: 30.0,
      ),
    );

    await repository.saveConfig(saved);
    final AsrConfig loaded = await repository.loadConfig();

    expect(loaded.modelId, 'whisper-tiny');
    expect(loaded.language, 'ja');
    expect(loaded.useItn, isFalse);
    expect(loaded.numThreads, 8);
    expect(loaded.partialInterval, 1.2);
    expect(loaded.inputGainDb, 6);
    expect(loaded.vad.threshold, 0.7);
    expect(loaded.vad.minSilenceDuration, 0.8);
    expect(loaded.vad.minSpeechDuration, 0.3);
    expect(loaded.vad.maxSpeechDuration, 30.0);
  });

  test('损坏或越界的普通设置回退到默认值', () async {
    final _FakePreferenceStore preferences = _FakePreferenceStore()
      ..strings['settings.asr.language'] = 'fr'
      ..ints['settings.asr.num_threads'] = 0
      ..doubles['settings.asr.partial_interval'] = double.nan
      ..doubles['settings.vad.threshold'] = 2.0
      ..doubles['settings.vad.min_silence_duration'] = -1.0;
    final AppSettingsRepository repository = AppSettingsRepository(
      preferences: preferences,
    );

    final AsrConfig loaded = await repository.loadConfig();
    final AsrConfig defaults = AsrConfig();

    expect(loaded.language, defaults.language);
    expect(loaded.numThreads, defaults.numThreads);
    expect(loaded.partialInterval, defaults.partialInterval);
    expect(loaded.vad.threshold, defaults.vad.threshold);
    expect(loaded.vad.minSilenceDuration, defaults.vad.minSilenceDuration);
  });

  test('普通设置和 API Key 使用不同的存储通道', () async {
    final _FakePreferenceStore preferences = _FakePreferenceStore();
    final _FakeSecretStore secrets = _FakeSecretStore();
    final AppSettingsRepository repository = AppSettingsRepository(
      preferences: preferences,
      secrets: TranslationSecrets(store: secrets),
    );

    await repository.saveConfig(AsrConfig(language: 'en'));
    await repository.translationSecrets.saveApiKey('key');

    expect(preferences.strings.values, isNot(contains('key')));
    expect(secrets.values[kTranslationApiKeyStorageKey], 'key');
  });

  test('离线模式可以持久化', () async {
    final _FakePreferenceStore preferences = _FakePreferenceStore();
    final AppSettingsRepository repository = AppSettingsRepository(
      preferences: preferences,
    );

    expect(await repository.loadOfflineMode(), isFalse);
    await repository.saveOfflineMode(true);
    expect(await repository.loadOfflineMode(), isTrue);
  });

  test('文稿布局与自定义样式独立保存，损坏的偏好安全回退', () async {
    final store = _FakePreferenceStore();
    final settings = AppSettingsRepository(preferences: store);
    const saved = (
      width: 322.0,
      docked: false,
      customStyle: SubtitleStyle(textColor: 0xFFFAE2AF),
    );
    expect(saved.customStyle.matchingPreset, isNull);
    await settings.saveSubtitleStyle(SubtitleStyle.cinema);
    await settings.saveReaderPreferences(saved);
    final reopened = AppSettingsRepository(preferences: store);
    expect(await reopened.loadReaderPreferences(), saved);
    expect(await reopened.loadSubtitleStyle(), SubtitleStyle.cinema);
    store.strings['settings.video.reader'] = '{"width":99999}';
    expect((await reopened.loadReaderPreferences())?.width, 540);
    store.strings['settings.video.reader'] = '{bad';
    expect(await reopened.loadReaderPreferences(), isNull);
    expect(await reopened.loadSubtitleStyle(), SubtitleStyle.cinema);
  });

  test('视频字幕样式可以持久化，损坏数据回退到默认值', () async {
    final _FakePreferenceStore preferences = _FakePreferenceStore();
    final AppSettingsRepository repository = AppSettingsRepository(
      preferences: preferences,
    );
    const SubtitleStyle saved = SubtitleStyle(
      fontSize: 24,
      textColor: 0xFFFFFF00,
      backgroundColor: 0xB3000000,
      position: SubtitlePosition.top,
    );

    await repository.saveSubtitleStyle(saved);
    expect(await repository.loadSubtitleStyle(), saved);

    preferences.strings['settings.video.subtitle_style'] = '{bad json';
    expect(await repository.loadSubtitleStyle(), const SubtitleStyle());
  });

  test('译文单独样式持久化往返；旧数据缺字段时跟随原文', () async {
    final _FakePreferenceStore preferences = _FakePreferenceStore();
    final AppSettingsRepository repository = AppSettingsRepository(
      preferences: preferences,
    );
    const SubtitleStyle saved = SubtitleStyle(
      fontSize: 24,
      secondaryFontSize: 18,
      secondaryTextColor: 0xFF81D4FA,
      secondaryBold: true,
      secondaryOutlineWidth: 2.5,
    );
    await repository.saveSubtitleStyle(saved);
    expect(await repository.loadSubtitleStyle(), saved);

    // 旧版本写的数据没有译文样式字段：读回来是「跟随原文」，视觉不变。
    preferences.strings['settings.video.subtitle_style'] =
        '{"fontSize":18.0,"textColor":4294967295,'
        '"backgroundColor":3338665984,"position":"bottom","bold":false,'
        '"boxEnabled":true,"outlineWidth":0.0,"outlineColor":4278190080,'
        '"bottomMargin":92.0,"bilingualOrder":"originalFirst"}';
    final SubtitleStyle legacy = await repository.loadSubtitleStyle();
    expect(legacy.secondaryFontSize, isNull);
    expect(legacy.secondaryTextColor, isNull);
    expect(legacy.effectiveSecondaryBold, legacy.bold);
    expect(legacy.effectiveSecondaryOutlineWidth, legacy.outlineWidth);
    expect(saved.copyWith(clearSecondary: true).hasSecondaryOverride, isFalse);
    expect(legacy.hasSecondaryOverride, isFalse);
    expect(legacy.effectiveSecondaryFontSize, 18.0);
    expect(legacy.effectiveSecondaryTextColor, 0xFFFFFFFF);
  });

  test('视频字幕默认关闭，显式配置和自动缓存开关可以持久化', () async {
    final AppSettingsRepository repository = AppSettingsRepository(
      preferences: _FakePreferenceStore(),
    );

    expect(
      await repository.loadVideoSubtitleSettings(),
      isA<VideoSubtitleSettings>()
          .having(
            (VideoSubtitleSettings value) => value.subtitlesEnabled,
            'subtitlesEnabled',
            isFalse,
          )
          .having(
            (VideoSubtitleSettings value) => value.translationEnabled,
            'translationEnabled',
            isFalse,
          )
          .having(
            (VideoSubtitleSettings value) => value.cacheEnabled,
            'cacheEnabled',
            isTrue,
          )
          .having(
            (VideoSubtitleSettings value) => value.displayMode,
            'displayMode',
            VideoSubtitleDisplayMode.off,
          ),
    );

    await repository.saveVideoSubtitleSettings(
      const VideoSubtitleSettings(
        subtitlesEnabled: true,
        translationEnabled: true,
        cacheEnabled: false,
        displayMode: VideoSubtitleDisplayMode.translation,
      ),
    );
    final VideoSubtitleSettings restored = await repository
        .loadVideoSubtitleSettings();
    expect(restored.subtitlesEnabled, isTrue);
    expect(restored.translationEnabled, isTrue);
    expect(restored.cacheEnabled, isFalse);
    expect(restored.displayMode, VideoSubtitleDisplayMode.translation);
  });

  test('最近项目会去重、置顶并限制数量，损坏数据回退为空列表', () async {
    final _FakePreferenceStore preferences = _FakePreferenceStore();
    final AppSettingsRepository repository = AppSettingsRepository(
      preferences: preferences,
    );

    for (int index = 0; index < kMaxRecentProjects + 2; index++) {
      await repository.rememberRecentProject('/tmp/project-$index.json');
    }
    List<String> recent = await repository.loadRecentProjects();
    expect(recent, hasLength(kMaxRecentProjects));
    expect(recent.first, '/tmp/project-${kMaxRecentProjects + 1}.json');
    expect(recent, isNot(contains('/tmp/project-0.json')));

    recent = await repository.rememberRecentProject('/tmp/project-3.json');
    expect(recent.first, '/tmp/project-3.json');
    expect(
      recent.where((String path) => path == '/tmp/project-3.json'),
      hasLength(1),
    );

    preferences.strings['settings.projects.recent'] = '{bad json';
    expect(await repository.loadRecentProjects(), isEmpty);
  });

  test('最近项目可以移除指定路径', () async {
    final _FakePreferenceStore preferences = _FakePreferenceStore();
    final AppSettingsRepository repository = AppSettingsRepository(
      preferences: preferences,
    );
    await repository.rememberRecentProject('/tmp/a.json');
    await repository.rememberRecentProject('/tmp/b.json');

    final List<String> recent = await repository.forgetRecentProject(
      '/tmp/a.json',
    );
    expect(recent, <String>['/tmp/b.json']);
  });

  test('第三方翻译 API 配置和术语表可以持久化，但不包含 API Key', () async {
    final _FakePreferenceStore preferences = _FakePreferenceStore();
    final AppSettingsRepository repository = AppSettingsRepository(
      preferences: preferences,
    );
    const TranslationApiSettings saved = TranslationApiSettings(
      endpoint: 'https://provider.example/v1/chat/completions',
      model: 'provider-translate',
      targetLanguage: 'ja',
      glossary: 'ASR=自動音声認識',
    );

    await repository.saveTranslationApiSettings(saved);
    final TranslationApiSettings loaded = await repository
        .loadTranslationApiSettings();

    expect(loaded.endpoint, saved.endpoint);
    expect(loaded.model, saved.model);
    expect(loaded.targetLanguage, saved.targetLanguage);
    expect(loaded.glossary, saved.glossary);
    expect(preferences.strings.values, isNot(contains('secret')));
  });

  test('AI 服务四项设置项可以持久化，自定义请求头进安全存储', () async {
    final _FakePreferenceStore preferences = _FakePreferenceStore();
    final _FakeSecretStore secrets = _FakeSecretStore();
    final AppSettingsRepository repository = AppSettingsRepository(
      preferences: preferences,
      secrets: TranslationSecrets(store: secrets),
    );

    await repository.saveTranslationApiSettings(
      const TranslationApiSettings(
        endpoint: 'https://provider.example/v1/chat/completions',
        model: 'm',
        targetLanguage: 'zh-CN',
        reasoningEffort: TranslationReasoningEffort.medium,
        maxConcurrency: 6,
        customHeaders: 'X-Org: team',
        promptTemplate: '口语化，%@',
      ),
    );

    final TranslationApiSettings loaded = await repository
        .loadTranslationApiSettings();
    expect(loaded.reasoningEffort, TranslationReasoningEffort.medium);
    expect(loaded.maxConcurrency, 6);
    expect(loaded.customHeaders, 'X-Org: team');
    expect(loaded.promptTemplate, '口语化，%@');
    // 请求头确实进了安全存储，不落在普通偏好里。
    expect(
      secrets.values[kTranslationCustomHeadersStorageKey],
      'X-Org: team',
    );
    expect(
      preferences.strings.values.join('\n'),
      isNot(contains('X-Org')),
    );

    // 并发越界收拢；空请求头清掉安全存储里的旧值。
    await repository.saveTranslationApiSettings(
      const TranslationApiSettings(
        endpoint: 'https://provider.example/v1/chat/completions',
        model: 'm',
        maxConcurrency: 99,
        reasoningEffort: TranslationReasoningEffort.high,
      ),
    );
    final TranslationApiSettings clamped = await repository
        .loadTranslationApiSettings();
    expect(clamped.maxConcurrency, 8);
    expect(clamped.customHeaders, isEmpty);
    expect(secrets.values.containsKey(kTranslationCustomHeadersStorageKey), isFalse);

    // 非法请求头在保存前就被拒绝，不会写进存储。
    expect(
      () => repository.saveTranslationApiSettings(
        const TranslationApiSettings(
          endpoint: 'https://provider.example/v1/chat/completions',
          model: 'm',
          customHeaders: '没有冒号',
        ),
      ),
      throwsArgumentError,
    );
    expect(secrets.values.containsKey(kTranslationCustomHeadersStorageKey), isFalse);
  });

  test('翻译服务预设可以新增、更新、删除并限制数量', () async {
    final _FakePreferenceStore preferences = _FakePreferenceStore();
    final AppSettingsRepository repository = AppSettingsRepository(
      preferences: preferences,
    );

    final TranslationApiSettings first = const TranslationApiSettings(
      endpoint: 'https://one.example/v1/chat/completions',
      model: 'one-model',
      targetLanguage: 'en',
      glossary: 'ASR=automatic speech recognition',
      customHeaders: 'X-Org: team',
    );
    final TranslationApiSettings second = const TranslationApiSettings(
      endpoint: 'https://two.example/v1/chat/completions',
      model: 'two-model',
      targetLanguage: 'ja',
    );

    List<TranslationProviderPreset> presets = await repository
        .saveTranslationProviderPreset(
          id: 'first',
          name: '第一个服务',
          settings: first,
        );
    expect(presets.single.id, 'first');
    // 请求头属于凭据：预设落普通偏好时不得带出，回读后也不应携带。
    expect(
      preferences.strings['settings.translation.provider_presets'],
      isNot(contains('X-Org')),
    );
    expect(
      (await repository.loadTranslationProviderPresets())
          .single
          .settings
          .customHeaders,
      isEmpty,
    );
    presets = await repository.saveTranslationProviderPreset(
      id: 'second',
      name: '第二个服务',
      settings: second,
    );
    expect(presets.map((TranslationProviderPreset value) => value.id), <String>[
      'second',
      'first',
    ]);

    presets = await repository.saveTranslationProviderPreset(
      id: 'first',
      name: '第一个服务',
      settings: second,
    );
    expect(presets, hasLength(2));
    expect(presets.last.settings.endpoint, second.endpoint);
    expect(
      preferences.strings['settings.translation.provider_presets'],
      isNot(contains('api-key')),
    );

    presets = await repository.deleteTranslationProviderPreset('first');
    expect(presets.map((TranslationProviderPreset value) => value.id), <String>[
      'second',
    ]);
    expect(await repository.loadTranslationProviderPresets(), hasLength(1));
  });
  test('全局主题模式与强调色可以持久化并在下一次加载时恢复', () async {
    final AppSettingsRepository repository = AppSettingsRepository(
      preferences: _FakePreferenceStore(),
      secrets: TranslationSecrets(store: _FakeSecretStore()),
    );

    expect(await repository.loadThemeMode(), ThemeMode.dark);
    expect(await repository.loadThemeAccent(), AppThemeAccent.graphite);

    await repository.saveThemeMode(ThemeMode.light);
    await repository.saveThemeAccent(AppThemeAccent.blue);

    expect(await repository.loadThemeMode(), ThemeMode.light);
    expect(await repository.loadThemeAccent(), AppThemeAccent.blue);
  });

  test('自动学习术语默认开启，可关闭并在重启后恢复', () async {
    final _FakePreferenceStore preferences = _FakePreferenceStore();
    final AppSettingsRepository repository = AppSettingsRepository(
      preferences: preferences,
    );
    expect(await repository.loadAutoGlossary(), isTrue);

    await repository.saveAutoGlossary(false);
    // 新仓库实例读同一份存储：应用重启后仍然生效。
    final AppSettingsRepository restarted = AppSettingsRepository(
      preferences: preferences,
    );
    expect(await restarted.loadAutoGlossary(), isFalse);
  });

  test('已学视频列表：读取时清理空行，超过上限只保留最近的', () async {
    final _FakePreferenceStore preferences = _FakePreferenceStore();
    final AppSettingsRepository repository = AppSettingsRepository(
      preferences: preferences,
    );
    expect(await repository.loadGlossaryLearnedVideos(), isEmpty);

    // 手写进存储的脏数据（空行、空格行）读取时被滤掉。
    preferences.strings['settings.translation.glossary_learned_videos'] =
        'a.vimpo\n\n   \nb.vimpo';
    expect(
      await repository.loadGlossaryLearnedVideos(),
      <String>['a.vimpo', 'b.vimpo'],
    );

    // 超出 kGlossaryLearnedVideosMax 时丢掉最早的，保留最近的一批。
    final List<String> many = <String>[
      for (int i = 0; i < kGlossaryLearnedVideosMax + 5; i++) 'v$i.vimpo',
    ];
    await repository.saveGlossaryLearnedVideos(many);
    final List<String> loaded = await repository.loadGlossaryLearnedVideos();
    expect(loaded, hasLength(kGlossaryLearnedVideosMax));
    expect(loaded.first, 'v5.vimpo');
    expect(loaded.last, 'v${kGlossaryLearnedVideosMax + 4}.vimpo');
  });
}

class _FakePreferenceStore implements PreferenceStore {
  final Map<String, String> strings = <String, String>{};
  final Map<String, bool> bools = <String, bool>{};
  final Map<String, int> ints = <String, int>{};
  final Map<String, double> doubles = <String, double>{};

  @override
  Future<String?> readString(String key) async => strings[key];

  @override
  Future<bool?> readBool(String key) async => bools[key];

  @override
  Future<int?> readInt(String key) async => ints[key];

  @override
  Future<double?> readDouble(String key) async => doubles[key];

  @override
  Future<void> writeString(String key, String value) async {
    strings[key] = value;
  }

  @override
  Future<void> writeBool(String key, bool value) async {
    bools[key] = value;
  }

  @override
  Future<void> writeInt(String key, int value) async {
    ints[key] = value;
  }

  @override
  Future<void> writeDouble(String key, double value) async {
    doubles[key] = value;
  }
}

class _FakeSecretStore implements SecretStore {
  final Map<String, String> values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async {
    values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    values.remove(key);
  }
}
