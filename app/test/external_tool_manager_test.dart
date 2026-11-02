/// 组件探测：按工具选版本参数（ffmpeg 一族只认 `-version`），结果带来源与版本。
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vsasr_app/src/download/download_models.dart';
import 'package:vsasr_app/src/download/external_tool_manager.dart';

/// 记录每次探测的参数；只有参数「对」时才报版本，
/// 模拟真实 ffmpeg 对 `--version` 报「Unrecognized option」并以非 0 退出。
class _StrictRunner implements ToolProcessRunner {
  final List<String> paths = <String>[];
  final List<List<String>> arguments = <List<String>>[];

  @override
  Future<String?> versionOf(
    String path, {
    List<String> arguments = const <String>['--version'],
  }) async {
    paths.add(path);
    this.arguments.add(arguments);
    final String name = path.split('/').last;
    if (name == 'ffmpeg' || name == 'ffprobe') {
      return arguments.join(' ') == '-version' ? '$name version 8.1.1' : null;
    }
    return arguments.join(' ') == '--version' ? '2026.01.01' : null;
  }
}

/// 什么都探测不到的替身。
class _NullRunner implements ToolProcessRunner {
  const _NullRunner();

  @override
  Future<String?> versionOf(
    String path, {
    List<String> arguments = const <String>['--version'],
  }) async => null;
}

void main() {
  late Directory tools;
  setUp(() => tools = Directory.systemTemp.createTempSync('vsasr_tools_test'));
  tearDown(() => tools.deleteSync(recursive: true));

  test('ffmpeg / ffprobe 用 -version 探测，yt-dlp 用 --version', () {
    expect(ExternalTool.ffmpeg.versionArguments, <String>['-version']);
    expect(ExternalTool.ffprobe.versionArguments, <String>['-version']);
    expect(ExternalTool.ytDlp.versionArguments, <String>['--version']);
  });

  test('自定义路径的 ffmpeg 能被探测到，并带回来源与版本', () async {
    final _StrictRunner runner = _StrictRunner();
    final ExternalToolManager manager = ExternalToolManager(
      runner: runner,
      toolsDirectory: tools,
      configuredPaths: <ExternalTool, String>{
        ExternalTool.ffmpeg: '/custom/bin/ffmpeg',
        ExternalTool.ytDlp: '/custom/bin/yt-dlp',
      },
    );

    final ToolResolution ffmpeg = await manager.resolve(ExternalTool.ffmpeg);
    expect(ffmpeg.available, isTrue);
    expect(ffmpeg.path, '/custom/bin/ffmpeg');
    expect(ffmpeg.source, '自定义');
    expect(ffmpeg.version, 'ffmpeg version 8.1.1');
    expect(runner.paths, <String>['/custom/bin/ffmpeg']);
    expect(runner.arguments.single, <String>['-version']);

    final ToolResolution ytDlp = await manager.resolve(ExternalTool.ytDlp);
    expect(ytDlp.available, isTrue);
    expect(ytDlp.version, '2026.01.01');
    expect(runner.paths.last, '/custom/bin/yt-dlp');
    expect(runner.arguments.last, <String>['--version']);
  });

  test('版本探测不通过时继续往后找，最终给出中文指引', () async {
    final ExternalToolManager manager = ExternalToolManager(
      runner: const _NullRunner(),
      toolsDirectory: tools,
      configuredPaths: <ExternalTool, String>{
        ExternalTool.ffmpeg: '/custom/bin/ffmpeg',
      },
    );
    final ToolResolution ffmpeg = await manager.resolve(ExternalTool.ffmpeg);
    expect(ffmpeg.available, isFalse);
    expect(ffmpeg.message, contains('未找到 ffmpeg'));
  });
}
