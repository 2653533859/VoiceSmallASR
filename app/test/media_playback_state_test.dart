import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vsasr_app/src/asr/segment.dart';
import 'package:vsasr_app/src/library/playback_subtitles.dart';
import 'package:vsasr_app/src/library/subtitle_availability.dart';
import 'package:vsasr_app/src/library/watch_history.dart';
import 'package:vsasr_app/src/video/video_subtitle_cache.dart';

void main() {
  test('历史保留手动选轨和自动选中的实际轨，旧记录默认自动', () {
    final restored = WatchEntry.decode(
      jsonEncode({
        'legacy': const WatchEntry(),
        'manual': const WatchEntry(audioTrackIndex: 1, autoAudioTrack: false),
        'auto': const WatchEntry(audioTrackIndex: 2),
      }),
    );
    expect(restored['legacy']!.autoAudioTrack, isTrue);
    expect(restored['legacy']!.audioTrackIndex, 0);
    expect(restored['manual']!.toggleFavorite().audioTrackIndex, 1);
    expect(restored['manual']!.copyWith(playedAt: 1).autoAudioTrack, isFalse);
    expect(restored['auto']!.audioTrackIndex, 2);
    expect(restored['auto']!.autoAudioTrack, isTrue);
  });

  const direct = WatchEntry(
    direct: true,
    playedAt: 10,
    position: Duration(milliseconds: 17833),
    duration: Duration(seconds: 62),
    favorite: true,
    mediaSignature: 'sig',
    subtitles: PlaybackSubtitles(
      mode: 'off',
      translationFirst: true,
      offsetMs: -600,
    ),
  );
  const library = WatchEntry(
    playedAt: 20,
    position: Duration(milliseconds: 5958),
    duration: Duration(seconds: 62),
  );
  WatchEntry link(WatchEntry entry) => direct.linkTo(
    path: '/tmp/a.mp4',
    id: 'a',
    signature: 'sig',
    existing: entry,
  );

  test('迁移按最后一次有效观看选进度，合并收藏和字幕偏好', () {
    final merged = link(library);
    expect(merged.position, library.position);
    expect(merged.direct, isFalse);
    expect(merged.favorite, isTrue);
    expect(merged.directSource, '/tmp/a.mp4');
    expect(merged.itemId, 'a');
    final reopened = WatchEntry.decode(jsonEncode({'item': merged}))['item']!;
    expect(reopened.subtitles.mode, 'off');
    expect(reopened.subtitles.offsetMs, -600);
    expect(reopened.subtitles.translationFirst, isTrue);
    expect(
      reopened
          .copyWith(position: Duration.zero)
          .toggleFavorite()
          .subtitles
          .mode,
      'off',
    );
    expect(link(library.copyWith(playedAt: 5)).position, direct.position);
    expect(
      link(library.copyWith(duration: Duration.zero)).position,
      direct.position,
    );
    expect(
      link(library.copyWith(position: const Duration(minutes: 20))).position,
      direct.position,
    );
    expect(
      link(library.copyWith(position: const Duration(seconds: 62))).resumable,
      isFalse,
    );
  });

  test('旧记录与损坏的偏好不会让其他进度和收藏失效', () {
    final item = library.toJson()
      ..['subtitles'] = {
        'mode': 5,
        'offsetMs': 1000000,
        'external': {'path': 1},
      };
    final data = WatchEntry.decode(
      jsonEncode({'old': library, 'broken': item, 'ok': direct}),
    );
    expect(data['old']!.subtitles.isEmpty, isTrue);
    expect(data['broken']!.subtitles.offsetMs, 60000);
    expect(data['broken']!.subtitles.external, isNull);
    expect(data['broken']!.subtitles.mode, isNull);
    expect(data['ok']!.favorite, isTrue);
  });

  late Directory root;
  setUp(() => root = Directory.systemTemp.createTempSync('media-state-'));
  tearDown(() => root.deleteSync(recursive: true));

  test('30 句双语按上次选择重新解析，文件变更、失效和重定位各自可辨', () async {
    final file = File('${root.path}/lines.srt');
    final text = List.generate(30, (i) {
      final sec = i.toString().padLeft(2, '0');
      return '${i + 1}\n00:00:$sec,000 --> 00:00:$sec,900\n渡船到岸了。\nThe ferry has arrived.\n\n';
    }).join();
    await file.writeAsString(text);
    final external = ExternalSubtitle.fromText(file.path, text, split: true);
    final serialized = jsonEncode({
      'x': direct.copyWith(
        subtitles: direct.subtitles.copyWith(external: external),
      ),
    });
    expect(serialized, isNot(contains('渡船')));
    final restored = WatchEntry.decode(serialized)['x']!.subtitles.external!;
    final index = SubtitleIndex();
    final info = await index.external(restored);
    expect(info.lines, 30);
    expect(info.state, SubtitleState.bilingual);
    expect(
      (await restored.load()).segments.last.translation,
      'The ferry has arrived.',
    );
    final unmodified = ExternalSubtitle.fromText(file.path, text, split: false);
    expect(
      (await index.external(unmodified)).state,
      SubtitleState.recognizedOnly,
    );
    final stamp = await file.lastModified();
    await file.writeAsString(text.replaceAll('到岸', '出发'));
    await file.setLastModified(stamp);
    expect(
      (await index.external(restored)).source,
      SubtitleSource.externalChanged,
    );
    await expectLater(restored.load(), throwsFormatException);
    final moved = await file.rename('${root.path}/moved.srt');
    expect(
      (await index.external(restored)).source,
      SubtitleSource.externalMissing,
    );
    await moved.writeAsString(text);
    expect(
      (await index.external(
        ExternalSubtitle.fromText(moved.path, text, split: true),
      )).lines,
      30,
    );
  });

  test('缓存只读查询核实分句、模型和原片变更，浏览不会延长缓存寿命', () async {
    final path = '${root.path}/play.mp4';
    final video = await File(path).writeAsString('sample');
    final cache = VideoSubtitleCache(rootDirectory: root);
    final index = SubtitleIndex();
    final transcript = TranscriptionResult(
      language: 'zh',
      duration: 13,
      segments: [
        for (var i = 0; i < 13; i++)
          Segment(
            text: '台词 $i',
            start: i.toDouble(),
            end: i + .95,
            language: 'zh',
            index: i,
          ),
      ],
    );
    final output = await cache.write(
      path,
      transcript,
      configurationScope: 'm1',
    );
    final jsonFile = File(output.replaceFirst(RegExp(r'\.srt$'), '.json'));
    await jsonFile.setLastModified(DateTime(2021));
    final before = await jsonFile.lastModified();
    final hit = await index.cached(cache, path, 'm1');
    expect(hit.lines, 13);
    expect(hit.state, SubtitleState.recognizedOnly);
    expect(hit.source, SubtitleSource.cache);
    expect(await jsonFile.lastModified(), before);
    expect((await index.cached(cache, path, 'm2')).available, isFalse);
    final moved = await video.rename('$path.moved');
    final offline = await index.cached(cache, path, 'm1', offline: true);
    expect(offline.source, SubtitleSource.offlineCache);
    expect(offline.available, isFalse);
    await moved.rename(path);
    await video.writeAsString('different sample');
    expect((await index.cached(cache, path, 'm1')).available, isFalse);
    await cache.write(path, transcript, configurationScope: 'm1');
    expect((await index.cached(cache, path, 'm1')).lines, 13);
    await cache.deleteMedia(path);
    expect((await index.cached(cache, path, 'm1')).available, isFalse);
    expect(SubtitleAvailability.draft.available, isFalse);
    expect(SubtitleAvailability.unknown.available, isFalse);
  });
}
