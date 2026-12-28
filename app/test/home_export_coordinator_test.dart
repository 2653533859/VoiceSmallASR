import 'package:flutter_test/flutter_test.dart';
import 'package:vsasr_app/src/asr/segment.dart';
import 'package:vsasr_app/src/ui/batch_transcription_controller.dart';
import 'package:vsasr_app/src/ui/home_export_coordinator.dart';

void main() {
  test('导出位置显示中文和空格，文件路径只解码一次并保留内容 URI', () {
    final exporter = HomeExportCoordinator();
    const path = '/tmp/电影 1/独立导出.srt';
    expect(exporter.savedLocation(Uri.parse(path)), path);
    expect(exporter.savedLocation(Uri.file(path)), path);
    expect(exporter.savedLocation(Uri.file('/tmp/原文%20.srt')), '/tmp/原文%20.srt');
    final content = Uri.parse('content://files/subtitles/%E5%AD%97%E5%B9%95');
    expect(exporter.savedLocation(content), content.toString());
    expect(exporter.savedLocation(Uri.parse('/tmp/x%EE.srt')), '/tmp/x%EE.srt');
  });

  const TranscriptionResult result = TranscriptionResult(
    language: 'en',
    duration: 1,
    segments: <Segment>[
      Segment(
        text: 'hello',
        start: 0,
        end: 1,
        words: <Word>[Word(text: 'hello', start: 0, end: 1)],
        language: 'en',
        index: 0,
      ),
    ],
  );

  test('批量导出为重名文件生成安全且不冲突的文件名', () async {
    final List<String> names = <String>[];
    final HomeBatchExportSummary summary = await HomeExportCoordinator()
        .exportBatch(
          items: <BatchItem>[
            BatchItem(
              path: '/tmp/episode.mp4',
              status: BatchItemStatus.completed,
              result: result,
            ),
            BatchItem(
              path: '/tmp/episode.mkv',
              status: BatchItemStatus.completed,
              result: result,
            ),
          ],
          format: 'SRT',
          saveFile:
              (
                String name,
                String content, {
                required String dialogTitle,
              }) async {
                names.add(name);
                expect(content, contains('hello'));
                expect(dialogTitle, startsWith('批量导出'));
                return '/tmp/$name';
              },
        );

    expect(summary.totalCount, 2);
    expect(summary.exportedCount, 2);
    expect(summary.failedCount, 0);
    expect(summary.cancelled, isFalse);
    expect(names, <String>['episode.srt', 'episode-2.srt']);
  });

  test('用户取消一个保存后停止剩余导出', () async {
    int calls = 0;
    final HomeBatchExportSummary summary = await HomeExportCoordinator()
        .exportBatch(
          items: <BatchItem>[
            BatchItem(
              path: '/tmp/one.wav',
              status: BatchItemStatus.completed,
              result: result,
            ),
            BatchItem(
              path: '/tmp/two.wav',
              status: BatchItemStatus.completed,
              result: result,
            ),
          ],
          format: 'vtt',
          saveFile:
              (
                String name,
                String content, {
                required String dialogTitle,
              }) async {
                calls++;
                return calls == 1 ? '/tmp/$name' : null;
              },
        );

    expect(summary.exportedCount, 1);
    expect(summary.totalCount, 2);
    expect(summary.cancelled, isTrue);
    expect(calls, 2);
  });

  test('拒绝不支持的导出格式', () async {
    await expectLater(
      HomeExportCoordinator().exportBatch(
        items: <BatchItem>[],
        format: 'xml',
        saveFile: (
          String name,
          String content, {
          required String dialogTitle,
        }) async => null,
      ),
      throwsArgumentError,
    );
  });
}
