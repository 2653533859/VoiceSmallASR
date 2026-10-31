/// 测试里等异步落定的工具。
///
/// **不要**用「睡固定时长」等真实异步：
///
/// ```dart
/// await Future<void>.delayed(const Duration(milliseconds: 50));  // 错
/// expect(controller.tasks.first.status, DownloadTaskStatus.failed);
/// ```
///
/// 这种写法单独跑通常没事，但全量跑时机器负载一高，50ms 就不够，
/// 断言会在状态还没变化时就执行——于是出现「偶发失败」。那种失败跟被测代码
/// 毫无关系，纯粹是没等到，排查起来却很费时间（本项目就中过三次）。
///
/// 正确做法是轮询到条件真的成立，等不到就超时报错、把问题显式暴露出来：
///
/// ```dart
/// await waitUntil(() => controller.tasks.first.status == DownloadTaskStatus.failed,
///     what: '任务失败');
/// ```
///
/// 注意区分两种情况：
/// - `testWidgets` 里 `await Future.delayed(...)` 配合 `tester.pump(duration)`
///   走的是**虚拟时钟**，是可靠的，不需要用这里的东西；
/// - `tester.runAsync(...)` 里的 `Future.delayed` 是**真实等待**，才有上述问题。
///
/// 另外，断言「某集合为空」前必须先等到**产生该集合的流程结束**，
/// 否则空集合可能只是「还没写入」，而不是「确实没有」。
library;

import 'dart:async';

/// 默认超时。给得比"够用"宽得多，偶发慢不会因为超时而失败。
const Duration defaultWaitTimeout = Duration(seconds: 10);

/// 轮询等 [condition] 成立。超时抛 [TimeoutException]。
Future<void> waitUntil(
  bool Function() condition, {
  String what = '条件',
  Duration timeout = defaultWaitTimeout,
  Duration interval = const Duration(milliseconds: 10),
}) async {
  final DateTime deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    if (condition()) return;
    await Future<void>.delayed(interval);
  }
  throw TimeoutException('等不到$what（${timeout.inMilliseconds}ms 超时）');
}
