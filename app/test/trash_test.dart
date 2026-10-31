import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:vsasr_app/src/library/trash.dart';

void main() {
  late Directory root;

  setUp(() {
    root = Directory.systemTemp.createTempSync('vsasr_trash_test');
  });

  tearDown(() {
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  /// HOME 指到临时目录，避免测试往用户真实废纸篓里丢东西。
  TrashService service() =>
      TrashService(environment: <String, String>{'HOME': p.join(root.path, 'home')});

  test('文件进废纸篓：原位置消失，内容出现在废纸篓', () async {
    final TrashService trash = service();
    if (!trash.supported) return; // Windows / iOS / Android 无废纸篓
    final File file = File(p.join(root.path, 'a.txt'))
      ..writeAsStringSync('hello');

    final TrashResult result = await trash.moveToTrash(file.path);

    expect(result.outcome, TrashOutcome.moved);
    expect(result.isGone, isTrue);
    expect(file.existsSync(), isFalse);
    expect(File(result.trashPath!).readAsStringSync(), 'hello');
  });

  test('目录连子文件一起进废纸篓', () async {
    final TrashService trash = service();
    if (!trash.supported) return;
    final Directory directory = Directory(p.join(root.path, '条目'))
      ..createSync();
    File(p.join(directory.path, 'cover.jpg')).writeAsStringSync('img');
    File(p.join(directory.path, 'video.zh.srt')).writeAsStringSync('1');

    final TrashResult result = await trash.moveToTrash(directory.path);

    expect(result.outcome, TrashOutcome.moved);
    expect(directory.existsSync(), isFalse);
    expect(File(p.join(result.trashPath!, 'cover.jpg')).existsSync(), isTrue);
    expect(
      File(p.join(result.trashPath!, 'video.zh.srt')).readAsStringSync(),
      '1',
    );
  });

  test('废纸篓里同名时加序号，不会互相覆盖', () async {
    final TrashService trash = service();
    if (!trash.supported) return;
    final File first = File(p.join(root.path, 'a.txt'))
      ..writeAsStringSync('first');
    await trash.moveToTrash(first.path);
    // 同名文件重新出现（用户又建了一个）再删一次。
    final File second = File(p.join(root.path, 'a.txt'))
      ..writeAsStringSync('second');

    final TrashResult result = await trash.moveToTrash(second.path);

    expect(result.outcome, TrashOutcome.moved);
    expect(File(result.trashPath!).readAsStringSync(), 'second');
    // 第一次进去的那份还在，没被覆盖。
    expect(result.trashPath, isNot(first.path));
  });

  test('没有 HOME 时判定为不支持，且一个字节都不删', () async {
    const TrashService trash = TrashService(environment: <String, String>{});
    final File file = File(p.join(root.path, 'keep.txt'))
      ..writeAsStringSync('keep');

    final TrashResult result = await trash.moveToTrash(file.path);

    expect(trash.supported, isFalse);
    expect(result.outcome, TrashOutcome.unsupported);
    expect(result.isGone, isFalse);
    expect(file.readAsStringSync(), 'keep');
  });

  test('路径不存在时返回失败而不是成功', () async {
    final TrashService trash = service();
    final TrashResult result = await trash.moveToTrash(
      p.join(root.path, 'nope.txt'),
    );

    expect(result.outcome, TrashOutcome.failed);
    expect(result.isGone, isFalse);
  });

  test('结果文案可直接给界面用', () {
    expect(const TrashResult(outcome: TrashOutcome.moved).description, '已移到废纸篓');
    expect(
      const TrashResult(outcome: TrashOutcome.deleted).description,
      '已永久删除',
    );
    expect(
      const TrashResult(outcome: TrashOutcome.failed, message: '磁盘满了')
          .description,
      '磁盘满了',
    );
  });
}
