/// 播放器弹窗：来源网页补录与网络流地址输入。
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:vsasr_app/src/settings/ui_strings.dart';
import 'package:vsasr_app/src/video/media_source.dart';

bool _useInlineInput(BuildContext context) =>
    Platform.isAndroid &&
    MediaQuery.orientationOf(context) == Orientation.landscape;

/// 横屏软键盘可能只留一行高度。让输入、取消和确认同排，错误提示可滚动。
Widget _playerInputDialog(
  BuildContext context, {
  required Widget title,
  required Widget content,
  required List<Widget> actions,
}) {
  if (_useInlineInput(context)) {
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: SizedBox(
        width: 580,
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          child: Row(
            children: [
              Expanded(child: content),
              const SizedBox(width: 8),
              ...actions,
            ],
          ),
        ),
      ),
    );
  }
  return AlertDialog(
    title: title,
    content: content,
    actions: actions,
    scrollable: Platform.isAndroid,
  );
}

/// 填「来源网页」的对话框：早年入库的条目没有记录来源，补上才能联网补画面。
class RemoteSourceDialog extends StatefulWidget {
  const RemoteSourceDialog({super.key, required this.initialValue});

  final String initialValue;

  @override
  State<RemoteSourceDialog> createState() => _RemoteSourceDialogState();
}

class _RemoteSourceDialogState extends State<RemoteSourceDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialValue,
  );
  String? _errorText;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final String value = _controller.text.trim();
    if (!isNetworkMediaSource(value)) {
      setState(
        () => _errorText = context.ui('请填完整网页地址，要以 http:// 或 https:// 开头'),
      );
      return;
    }
    Navigator.of(context).pop(value);
  }

  @override
  Widget build(BuildContext context) {
    return _playerInputDialog(
      context,
      title: Text(context.ui('来源网页')),
      content: TextField(
        key: const Key('videoRemoteSourceUrl'),
        controller: _controller,
        autofocus: true,
        autocorrect: false,
        enableSuggestions: false,
        keyboardType: TextInputType.url,
        decoration: InputDecoration(
          labelText: context.ui('原始视频页面'),
          isDense: _useInlineInput(context),
          helperText: _useInlineInput(context)
              ? null
              : context.ui('联网补画面时用它重新解析直链，直链本身会过期'),
          helperMaxLines: 2,
          errorText: _errorText,
          border: const OutlineInputBorder(),
        ),
        onSubmitted: (_) => _submit(),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.ui('取消')),
        ),
        FilledButton(
          key: const Key('saveRemoteSource'),
          onPressed: _submit,
          child: Text(context.ui('保存')),
        ),
      ],
    );
  }
}

/// 打开网络地址对话框：校验 http/https，返回 trimmed 后的地址。
class NetworkStreamDialog extends StatefulWidget {
  const NetworkStreamDialog({super.key});

  @override
  State<NetworkStreamDialog> createState() => _NetworkStreamDialogState();
}

class _NetworkStreamDialogState extends State<NetworkStreamDialog> {
  final _controller = TextEditingController();
  final _focus = FocusNode();
  String? _errorText;

  @override
  void dispose() {
    _focus.dispose();
    _controller.dispose();
    super.dispose();
  }

  Future<void> _pasteUrl() async {
    // 不在打开对话框时读取剪贴板，仅响应用户主动粘贴。
    String? text;
    try {
      text = (await Clipboard.getData(Clipboard.kTextPlain))?.text?.trim();
    } on PlatformException {
      if (mounted) setState(() => _errorText = context.ui('无法读取剪贴板'));
      return;
    }
    if (!mounted || _controller.text.isNotEmpty) return;
    _focus.requestFocus();
    if (text == null || text.isEmpty) {
      setState(() => _errorText = context.ui('剪贴板中没有网址文本'));
      return;
    }
    _controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    setState(() => _errorText = null);
  }

  void _submit() {
    // 中文输入法可能输入全角冒号。只校正协议与端口，不改动路径和查询串。
    final value = _controller.text.trim().replaceFirstMapped(
      RegExp(r'^(https?)[:：]//([^/?#]*)', caseSensitive: false),
      (match) {
        final host = match[2]!.replaceFirst(RegExp(r'：(?=\d+$)'), ':');
        return '${match[1]}://$host';
      },
    );
    final uri = Uri.tryParse(value);
    final scheme = uri?.scheme.toLowerCase();
    String? error;
    if (!isNetworkMediaSource(value) &&
        !RegExp(r'^https?://', caseSensitive: false).hasMatch(value)) {
      error = scheme == null || scheme.isEmpty
          ? context.ui('请填完整的地址，要以 http:// 或 https:// 开头')
          : context.ui('暂不支持 %1:// 地址', [scheme]);
    } else if (uri == null ||
        uri.host.isEmpty ||
        uri.host.contains(RegExp(r'\s|%20', caseSensitive: false)) ||
        value.contains(RegExp(r'[\r\n\t]')) ||
        (uri.hasPort && (uri.port < 1 || uri.port > 65535))) {
      error = context.ui('请检查网址中的主机名和端口');
    }
    if (error != null) {
      setState(() => _errorText = error);
      _focus.requestFocus();
      _controller.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _controller.text.length,
      );
      return;
    }
    Navigator.of(context).pop(value);
  }

  @override
  Widget build(BuildContext context) {
    return _playerInputDialog(
      context,
      title: Text(context.ui('打开网址')),
      content: SizedBox(
        width: 404,
        child: TextField(
          key: const Key('videoStreamUrl'),
          controller: _controller,
          focusNode: _focus,
          autofocus: true,
          autocorrect: false,
          enableSuggestions: false,
          keyboardType: TextInputType.url,
          textInputAction: TextInputAction.go,
          onChanged: (_) {
            if (_errorText != null) setState(() => _errorText = null);
          },
          decoration: InputDecoration(
            labelText: context.ui('视频地址'),
            hintText: 'https://example.com/video.mp4',
            isDense: _useInlineInput(context),
            helperText: _useInlineInput(context)
                ? null
                : context.ui('支持 MP4、HLS 等直链。在线播放，不加入影视库。'),
            helperMaxLines: 3,
            errorText: _errorText,
            errorMaxLines: 3,
            border: const OutlineInputBorder(),
            suffixIcon: ValueListenableBuilder<TextEditingValue>(
              valueListenable: _controller,
              builder: (_, value, _) => value.text.isEmpty
                  ? IconButton(
                      key: const Key('pasteStreamUrl'),
                      tooltip: context.ui('粘贴网址'),
                      icon: const Icon(Icons.content_paste_rounded, size: 17),
                      onPressed: _pasteUrl,
                    )
                  : IconButton(
                      key: const Key('clearStreamUrl'),
                      tooltip: context.ui('清空网址'),
                      icon: const Icon(Icons.cancel, size: 16),
                      onPressed: () {
                        _controller.clear();
                        setState(() => _errorText = null);
                        _focus.requestFocus();
                      },
                    ),
            ),
          ),
          onSubmitted: (_) => _submit(),
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.ui('取消')),
        ),
        FilledButton(onPressed: _submit, child: Text(context.ui('播放'))),
      ],
    );
  }
}

/// 支持纯秒数、分:秒和时:分:秒，可附毫秒。多段输入不接受 1:75 这样的时间。
Duration? parsePlayerTime(String text) {
  final parts = text
      .trim()
      .replaceAll('：', ':')
      .replaceAll('。', '.')
      .replaceAll('．', '.')
      .split(':');
  if (parts.length > 3 ||
      !RegExp(r'^\d{1,7}(\.\d{1,3})?$').hasMatch(parts.last)) {
    return null;
  }
  final seconds = double.parse(parts.last);
  if (parts.length > 1 && seconds >= 60) return null;
  var total = 0;
  for (int i = 0; i < parts.length - 1; i++) {
    if (!RegExp(r'^\d{1,6}$').hasMatch(parts[i])) return null;
    final value = int.parse(parts[i]);
    if (i > 0 && value >= 60) return null;
    total = total * 60 + value;
  }
  return Duration(minutes: total, milliseconds: (seconds * 1000).round());
}

class JumpToTimeDialog extends StatefulWidget {
  const JumpToTimeDialog({
    super.key,
    required this.position,
    required this.duration,
  });

  final Duration position;
  final Duration duration;

  @override
  State<JumpToTimeDialog> createState() => _JumpToTimeDialogState();
}

class _JumpToTimeDialogState extends State<JumpToTimeDialog> {
  final input = TextEditingController();
  String? error;

  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  void submit() {
    final target = parsePlayerTime(input.text);
    if (target == null || target > widget.duration) {
      setState(() => error = target == null ? '请输入秒数或有效的时间码' : '已超出媒体时长');
      return;
    }
    Navigator.pop(context, target);
  }

  @override
  Widget build(BuildContext context) => _playerInputDialog(
    context,
    title: const Text(
      '跳转至',
      style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
    ),
    content: SizedBox(
      width: 270,
      child: TextField(
        key: const Key('playerJumpInput'),
        autofocus: true,
        controller: input,
        onSubmitted: (_) => submit(),
        onChanged: (_) {
          if (error != null) setState(() => error = null);
        },
        decoration: InputDecoration(
          isDense: _useInlineInput(context),
          labelText: _useInlineInput(context)
              ? '跳转至 · 时长 ${widget.duration.toString().split('.').first}'
              : null,
          hintText: widget.position.toString().split('.').first,
          helperMaxLines: Platform.isAndroid ? 2 : null,
          helperText: _useInlineInput(context)
              ? null
              : '时长 ${widget.duration.toString().split('.').first}，也可直接输入秒数',
          errorText: error,
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(onPressed: submit, child: const Text('跳转')),
    ],
  );
}
