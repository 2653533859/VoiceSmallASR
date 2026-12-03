/// 播放器弹窗：来源网页补录与网络流地址输入。
library;

import 'package:flutter/material.dart';
import 'package:vsasr_app/src/settings/ui_strings.dart';
import 'package:vsasr_app/src/video/media_source.dart';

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
    return AlertDialog(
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
          helperText: context.ui('联网补画面时用它重新解析直链，直链本身会过期'),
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
  late final TextEditingController _controller = TextEditingController();
  String? _errorText;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final String value = _controller.text.trim();
    final Uri? uri = Uri.tryParse(value);
    final String? scheme = uri?.scheme.toLowerCase();
    if (!isNetworkMediaSource(value)) {
      setState(() {
        _errorText = scheme == null || scheme.isEmpty
            ? '请填完整的地址，要以 http:// 或 https:// 开头'
            : '暂不支持 $scheme:// 地址';
      });
      return;
    }
    Navigator.of(context).pop(value);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('打开网络地址'),
      content: TextField(
        key: const Key('videoStreamUrl'),
        controller: _controller,
        autofocus: true,
        autocorrect: false,
        enableSuggestions: false,
        keyboardType: TextInputType.url,
        decoration: InputDecoration(
          labelText: '视频地址',
          helperText: '支持 mp4 直链与 m3u8（HLS）',
          helperMaxLines: 2,
          errorText: _errorText,
          border: const OutlineInputBorder(),
        ),
        onSubmitted: (_) => _submit(),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(onPressed: _submit, child: const Text('播放')),
      ],
    );
  }
}
