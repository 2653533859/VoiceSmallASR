/// 识别模型选择器：列出可选模型、逐个显示下载状态，支持下载与删除。
///
/// 照 Vimpo 的做法：模型不让应用替用户决定，列出来自己选、自己下。
/// 这里只负责展示与发命令，真正的下载/删除/切换都在 [TranscribeController] 里。
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:vsasr_app/src/asr/asr_models.dart';
import 'package:vsasr_app/src/ui/theme/studio_theme.dart';
import 'package:vsasr_app/src/ui/transcribe_controller.dart';

/// 可选识别模型列表。
class AsrModelPicker extends StatefulWidget {
  const AsrModelPicker({
    super.key,
    required this.controller,
    this.enabled = true,
    this.onChanged,
  });

  final TranscribeController controller;

  /// 识别任务进行中时禁用交互（切换模型会清掉已加载的识别器）。
  final bool enabled;

  /// 发生过切换 / 下载 / 删除时回调，供外层判断要不要刷新。
  final VoidCallback? onChanged;

  @override
  State<AsrModelPicker> createState() => _AsrModelPickerState();
}

class _AsrModelPickerState extends State<AsrModelPicker> {
  /// 本地已就绪的模型 id。
  final Set<String> _ready = <String>{};

  /// 正在下载的模型 id。
  String? _pendingId;

  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  /// 逐项查询本地是否已就绪。
  ///
  /// 单个模型查询失败（例如拿不到应用目录）只影响这一项，不能让整块空白，
  /// 因此每项单独兜底并降级为「未下载」。
  Future<void> _refresh() async {
    final Set<String> ready = <String>{};
    for (final AsrModelOption option in kAsrModelOptions) {
      try {
        if (await widget.controller.isModelReady(option)) {
          ready.add(option.id);
        }
      } on Object {
        // 忽略：按未下载处理。
      }
    }
    if (!mounted) return;
    setState(() {
      _ready
        ..clear()
        ..addAll(ready);
      _loading = false;
    });
  }

  Future<void> _select(AsrModelOption option) async {
    if (!widget.enabled) return;
    if (option.id == widget.controller.currentModel.id) return;
    await widget.controller.selectModel(option);
    if (!mounted) return;
    widget.onChanged?.call();
    // 选中的模型没下过就顺势问一句要不要下；Vimpo 也是选完即下。
    if (!_ready.contains(option.id)) await _askDownload(option);
  }

  /// 下载确认。返回是否继续。
  Future<bool> _askDownload(AsrModelOption option) async {
    final bool? go = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: const Text('下载识别模型？'),
        content: Text(
          '${option.label}（${option.sizeLabel}）尚未下载。'
          '现在下载后即可用于识别，也可以稍后手动下载。\n\n${option.note}',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('稍后'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('下载'),
          ),
        ],
      ),
    );
    if (go != true) return false;
    await _download(option);
    return true;
  }

  Future<void> _download(AsrModelOption option) async {
    setState(() => _pendingId = option.id);
    await widget.controller.downloadModel(option: option);
    if (!mounted) return;
    await _refresh();
    if (!mounted) return;
    setState(() => _pendingId = null);
    widget.onChanged?.call();
  }

  Future<void> _confirmDelete(AsrModelOption option) async {
    final bool? go = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: const Text('删除这个模型？'),
        content: Text('将删除 ${option.label}（${option.sizeLabel}）的本地文件。'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (go != true) return;
    if (!mounted) return;
    setState(() => _pendingId = option.id);
    await widget.controller.deleteModel(option: option);
    if (!mounted) return;
    await _refresh();
    if (!mounted) return;
    setState(() => _pendingId = null);
    widget.onChanged?.call();
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final String currentId = widget.controller.currentModel.id;
    final bool enabled = widget.enabled;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Card(
          margin: EdgeInsets.zero,
          color: StudioColors.chromeCard,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: BorderSide(color: StudioColors.chromeOutlineStrong, width: 0.8),
          ),
          clipBehavior: Clip.antiAlias,
          child: RadioGroup<String>(
            groupValue: currentId,
            onChanged: (String? value) {
              final AsrModelOption? picked = _find(value);
              if (picked != null) unawaited(_select(picked));
            },
            child: Column(
              children: <Widget>[
                for (final AsrModelOption option in kAsrModelOptions)
                  _AsrModelTile(
                    option: option,
                    groupId: currentId,
                    ready: _ready.contains(option.id),
                    loading: _loading,
                    pending: _pendingId == option.id,
                    enabled: enabled && _pendingId == null,
                    onSelect: () => _select(option),
                    onDownload: () => _download(option),
                    onDelete: () => _confirmDelete(option),
                  ),
              ],
            ),
          ),
        ),
        if (_isCantoneseWithWhisper(currentId)) ...<Widget>[
          const SizedBox(height: 6),
          Text(
            'Whisper 不支持粤语，当前语言会被当作自动检测处理；'
            '要识别粤语请选 SenseVoice。',
            key: const Key('asrModelLanguageWarning'),
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.error,
            ),
          ),
        ],
      ],
    );
  }

  /// 按 id 找模型；找不到返回 null（[asrModelById] 会回落到默认，这里要区分）。
  AsrModelOption? _find(String? id) {
    if (id == null) return null;
    for (final AsrModelOption option in kAsrModelOptions) {
      if (option.id == id) return option;
    }
    return null;
  }

  bool _isCantoneseWithWhisper(String currentId) {
    if (widget.controller.config.language.trim().toLowerCase() != 'yue') {
      return false;
    }
    return asrModelById(currentId).isWhisper;
  }
}

/// 单个模型行。
class _AsrModelTile extends StatelessWidget {
  const _AsrModelTile({
    required this.option,
    required this.groupId,
    required this.ready,
    required this.loading,
    required this.pending,
    required this.enabled,
    required this.onSelect,
    required this.onDownload,
    required this.onDelete,
  });

  final AsrModelOption option;

  /// 当前选中的模型 id，单选组用它判断选中态。
  final String groupId;

  final bool ready;
  final bool loading;
  final bool pending;
  final bool enabled;
  final VoidCallback onSelect;
  final VoidCallback onDownload;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      key: Key('asrModelTile-${option.id}'),
      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
      enabled: enabled,
      leading: Radio<String>(
        key: Key('asrModelRadio-${option.id}'),
        value: option.id,
        activeColor: StudioColors.primary,
        enabled: enabled && !pending,
      ),
      title: Text(
        option.label,
        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: StudioColors.textPrimary),
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            option.note,
            style: TextStyle(fontSize: 11, color: StudioColors.warmTextQuaternary),
          ),
          const SizedBox(height: 2),
          Text(
            '${option.sizeLabel} · ${_stateText()}',
            key: Key('asrModelState-${option.id}'),
            style: TextStyle(
              fontSize: 10.5,
              color: ready ? StudioColors.success : StudioColors.primary,
              fontWeight: FontWeight.w500,
            ),
          ),
          if (pending) ...<Widget>[
            const SizedBox(height: 6),
            LinearProgressIndicator(minHeight: 2, color: StudioColors.primary),
          ],
        ],
      ),
      trailing: pending
          ? SizedBox.square(
              dimension: 20,
              child: CircularProgressIndicator(strokeWidth: 2, color: StudioColors.primary),
            )
          : ready
          ? IconButton(
              key: Key('asrModelDelete-${option.id}'),
              icon: Icon(Icons.delete_outline, size: 18, color: StudioColors.error),
              tooltip: '删除此模型',
              onPressed: enabled ? onDelete : null,
            )
          : TextButton(
              key: Key('asrModelDownload-${option.id}'),
              onPressed: enabled ? onDownload : null,
              child: Text('下载', style: TextStyle(color: StudioColors.primary)),
            ),
      onTap: enabled ? onSelect : null,
    );
  }

  String _stateText() {
    if (loading) return '检查中…';
    if (pending) return '处理中…';
    return ready ? (groupId == option.id ? '已下载 · 使用中' : '已下载') : '未下载';
  }
}
