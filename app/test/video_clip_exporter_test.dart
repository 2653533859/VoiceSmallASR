import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vsasr_app/src/video/clip_exporter.dart';

void main() {
  test('VideoClipExporter 校验无效起止时间', () async {
    const VideoClipExporter exporter = VideoClipExporter();
    expect(
      () => exporter.cutClip(
        inputPath: '/tmp/non_existent.mp4',
        outputDirectory: '/tmp',
        startSeconds: 10.0,
        endSeconds: 5.0,
      ),
      throwsA(isA<ArgumentError>()),
    );
  });

  test('VideoClipExporter 在不存在源文件时抛出 FileSystemException', () async {
    const VideoClipExporter exporter = VideoClipExporter();
    expect(
      () => exporter.cutClip(
        inputPath: '/tmp/absolutely_non_existent_12345.mp4',
        outputDirectory: '/tmp',
        startSeconds: 0.0,
        endSeconds: 5.0,
      ),
      throwsA(isA<FileSystemException>()),
    );
  });
}
