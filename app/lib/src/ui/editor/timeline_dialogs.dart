/// 退出、清空和替换工程共用同一套保存决策。
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:path/path.dart' as p;
import 'package:vsasr_app/src/editor/timeline_editor_controller.dart';
import 'package:vsasr_app/src/editor/timeline_project.dart';
import 'package:vsasr_app/src/editor/timeline_recovery.dart';
import 'package:vsasr_app/src/settings/ui_strings.dart';

enum _Choice { save, discard }

String _summary(BuildContext context, TimelineProject project) =>
    context.ui('%1 条轨道 · %2 个片段 · %3 份素材', [
      project.tracks.length,
      project.tracks.fold<int>(0, (n, t) => n + t.clips.length),
      project.sources.length,
    ]);

Future<_Choice?> _ask(
  BuildContext context,
  TimelineEditorController editor,
  String title,
) => showDialog<_Choice>(
  context: context,
  barrierDismissible: false,
  builder: (ctx) {
    void cancel() => Navigator.pop(ctx);
    final compact = MediaQuery.sizeOf(ctx).height < 240;
    final name = editor.projectName ?? ctx.ui('未命名工程');
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): cancel},
      child: Dialog(
        key: const Key('timelineUnsaved'),
        backgroundColor: Theme.of(ctx).colorScheme.surface,
        insetPadding: const EdgeInsets.all(8),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: SingleChildScrollView(
            padding: EdgeInsets.all(compact ? 10 : 22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: Theme.of(ctx).textTheme.titleMedium),
                SizedBox(height: compact ? 2 : 12),
                Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
                if (!compact) ...[
                  Text(
                    _summary(ctx, editor.project),
                    style: Theme.of(ctx).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 12),
                  Text(ctx.ui('“不保存”会丢弃本次修改，保留原素材和字幕草稿。')),
                ],
                SizedBox(height: compact ? 2 : 20),
                Align(
                  alignment: Alignment.centerRight,
                  child: Wrap(
                    alignment: WrapAlignment.end,
                    spacing: 6,
                    children: [
                      TextButton(
                        key: const Key('editorConfirm'),
                        style: TextButton.styleFrom(
                          foregroundColor: Theme.of(ctx).colorScheme.error,
                        ),
                        onPressed: () => Navigator.pop(ctx, _Choice.discard),
                        child: Text(ctx.ui('不保存')),
                      ),
                      OutlinedButton(
                        onPressed: cancel,
                        child: Text(ctx.ui('取消')),
                      ),
                      FilledButton(
                        key: const Key('timelineSaveBeforeLeaving'),
                        autofocus: true,
                        onPressed: () => Navigator.pop(ctx, _Choice.save),
                        child: Text(ctx.ui('保存')),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  },
);

/// 只在用户选择保存、且磁盘上的内容未被他人修改时写回原路径。
/// 新工程、恢复副本和显式另存均交由用户选择位置。
Future<bool> saveTimeline(
  BuildContext context,
  TimelineEditorController editor, {
  required Future<String?> Function(String)? pickPath,
  String? currentMedia,
  bool saveAs = false,
}) async {
  final project = editor.project;
  final name =
      editor.projectName ?? '工程.${TimelineEditorController.fileExtension}';
  var path = saveAs ? null : editor.projectPath;
  var copy = editor.projectName != null && editor.projectPath == null;
  while (context.mounted && identical(project, editor.project)) {
    String? message;
    try {
      final target =
          path ??
          await pickPath?.call(
            copy
                ? editor.strings.ui('%1 - 副本.vtimeline', [
                    p.basenameWithoutExtension(name),
                  ])
                : name,
          );
      if (target == null || target.isEmpty || !context.mounted) return false;
      if (!identical(project, editor.project)) return false;
      final saved = await editor.saveTo(target, currentMedia: currentMedia);
      if (saved != null &&
          !editor.modified &&
          identical(project, editor.project)) {
        return true;
      }
      message = saved == null
          ? editor.status
          : editor.strings.ui('当前剪辑已变更，请重试。');
    } on Object {
      message = editor.strings.ui('无法选择保存位置，请重试。');
    }
    if (!context.mounted) return false;
    final retry = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Theme.of(ctx).colorScheme.surface,
        scrollable: true,
        title: Text(ctx.ui('工程未保存')),
        content: Text(message ?? ctx.ui('请检查保存位置、可用空间和写入权限。')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(ctx.ui('返回编辑')),
          ),
          if (pickPath != null && identical(project, editor.project))
            FilledButton(
              key: const Key('timelineRetrySaveAs'),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(ctx.ui('另存为…')),
            ),
        ],
      ),
    );
    if (retry != true) return false;
    path = null;
    copy = true;
  }
  return false;
}

/// “不保存”仅允许继续，不提前删除副本。由成功的载入、重置或退出完成清理。
Future<bool> protectTimeline(
  BuildContext context,
  TimelineEditorController editor, {
  required String title,
  required Future<String?> Function(String)? pickPath,
  required Future<bool> Function() proceed,
  String? currentMedia,
}) => editor.runProjectAction(() async {
  editor.strings = context.strings;
  final project = editor.project;
  if (editor.modified) {
    final choice = await _ask(context, editor, title);
    if (choice == null ||
        !context.mounted ||
        !identical(project, editor.project)) {
      return false;
    }
    if (choice == _Choice.save &&
        !await saveTimeline(
          context,
          editor,
          pickPath: pickPath,
          currentMedia: currentMedia,
        )) {
      return false;
    }
  }
  if (!context.mounted || !identical(project, editor.project)) return false;
  return proceed();
});

String draftTime(DateTime value) {
  final date = value.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${date.year}-${two(date.month)}-${two(date.day)} ${two(date.hour)}:${two(date.minute)}';
}

Future<bool?> reviewTimelineDraft(
  BuildContext context,
  TimelineDraft draft, {
  required bool hasMore,
}) {
  final project = draft.project;
  return showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: Theme.of(ctx).colorScheme.surface,
      scrollable: true,
      title: Text(ctx.ui('查看剪辑草稿')),
      content: SizedBox(
        width: 370,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              draft.name ?? ctx.ui('未命名工程'),
              style: Theme.of(ctx).textTheme.titleSmall,
            ),
            Text(draftTime(draft.modified)),
            const SizedBox(height: 12),
            Text(_summary(ctx, project)),
            for (final track in project.tracks)
              Text(
                ctx.ui('%1 · %2 个片段', [
                  project.titleOf(track, ctx.strings),
                  track.clips.length,
                ]),
              ),
            const Divider(),
            for (final source in project.sources)
              Tooltip(message: source, child: Text(p.basename(source))),
            if (project.subtitlePath case final path?)
              Text(ctx.ui('字幕 · %1', [p.basename(path)])),
            Text(
              '${project.outputSize} · ${ctx.ui(project.exportMode == TimelineExportMode.fast ? '尽量流复制' : '重编码（帧精确）')}',
            ),
            const SizedBox(height: 12),
            Text(
              ctx.ui('恢复后仍需保存工程。不会打开或改动原素材。'),
              style: Theme.of(ctx).textTheme.bodySmall,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: Text(ctx.ui('丢弃…')),
        ),
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: Text(ctx.ui(hasMore ? '稍后 · 下一份' : '稍后')),
        ),
        FilledButton(
          key: const Key('timelineRecover'),
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(ctx.ui('恢复剪辑工程')),
        ),
      ],
    ),
  );
}
