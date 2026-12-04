/// 反馈对话框：选类型、写正文、可选填邮箱，一次提交。
///
/// 与 Vimpo 的 FeedbackCenter 一样是个独立小窗口，任何页面都能唤起；
/// 不同点是这里把"要发到哪"显式写在界面上，用户看得见再点发送。
library;

import 'package:flutter/material.dart';

import 'package:vsasr_app/src/diagnostics/feedback_center.dart';
import 'package:vsasr_app/src/settings/ui_strings.dart';
import 'package:vsasr_app/src/ui/theme/studio_theme.dart';

class FeedbackDialog extends StatefulWidget {
  const FeedbackDialog({
    super.key,
    required this.center,
    this.includeDiagnostics = true,
  });

  final FeedbackCenter center;

  /// 「附带诊断信息」开关的初始值：由设置页里保存的偏好播种。
  final bool includeDiagnostics;

  @override
  State<FeedbackDialog> createState() => _FeedbackDialogState();
}

class _FeedbackDialogState extends State<FeedbackDialog> {
  FeedbackKind _kind = FeedbackKind.bug;
  late final TextEditingController _message = TextEditingController();
  late final TextEditingController _contact = TextEditingController();
  late bool _includeDiagnostics = widget.includeDiagnostics;
  bool _sending = false;
  String? _status;
  bool _sent = false;

  @override
  void initState() {
    super.initState();
    _message.addListener(_refresh);
  }

  @override
  void dispose() {
    _message.removeListener(_refresh);
    _message.dispose();
    _contact.dispose();
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  FeedbackDraft get _draft => FeedbackDraft(
    kind: _kind,
    message: _message.text,
    contact: _contact.text,
    includeDiagnostics: _includeDiagnostics,
  );

  Future<void> _send() async {
    final String? problem = _draft.validate();
    if (problem != null) {
      setState(() => _status = problem);
      return;
    }
    setState(() {
      _sending = true;
      _status = null;
    });
    final FeedbackResult result = await widget.center.send(_draft);
    if (!mounted) return;
    setState(() {
      _sending = false;
      _sent = result is FeedbackAccepted;
      _status = switch (result) {
        FeedbackAccepted(:final String? ticket) =>
          ticket == null
              ? context.ui('已提交，感谢反馈！')
              : context.ui('已提交，工单号 %1', <Object>[ticket]),
        FeedbackRejected(:final String message) => message,
      };
    });
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final int length = _message.text.trim().length;
    return AlertDialog(
      title: Text(context.ui('发送反馈')),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                context.ui('接收地址：%1', <Object>[
                  widget.center.endpoint.trim().isEmpty
                      ? context.ui('（未配置，请先在设置里填写）')
                      : widget.center.endpoint.trim(),
                ]),
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<FeedbackKind>(
                key: const Key('feedbackKind'),
                initialValue: _kind,
                decoration: InputDecoration(
                  labelText: context.ui('类型'),
                  border: const OutlineInputBorder(),
                ),
                items: <DropdownMenuItem<FeedbackKind>>[
                  for (final FeedbackKind kind in FeedbackKind.values)
                    DropdownMenuItem<FeedbackKind>(
                      value: kind,
                      child: Text(kind.label),
                    ),
                ],
                onChanged: (FeedbackKind? value) {
                  if (value != null) setState(() => _kind = value);
                },
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('feedbackMessage'),
                controller: _message,
                maxLines: 6,
                minLines: 4,
                maxLength: FeedbackDraft.maxMessageLength,
                enabled: !_sending,
                decoration: InputDecoration(
                  labelText: context.ui('正文'),
                  alignLabelWithHint: true,
                  hintText: context.ui('哪里不对、期望是什么、怎么复现'),
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                key: const Key('feedbackContact'),
                controller: _contact,
                enabled: !_sending,
                autocorrect: false,
                enableSuggestions: false,
                keyboardType: TextInputType.emailAddress,
                decoration: InputDecoration(
                  labelText: context.ui('邮箱（选填）'),
                  helperText: context.ui('需要回复时填；不填就是匿名反馈'),
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 4),
              SwitchListTile(
                key: const Key('feedbackIncludeDiagnostics'),
                contentPadding: EdgeInsets.zero,
                value: _includeDiagnostics,
                onChanged: _sending
                    ? null
                    : (bool value) =>
                          setState(() => _includeDiagnostics = value),
                title: Text(context.ui('附带诊断信息')),
                subtitle: Text(context.ui('版本号、平台、识别语言与线程数；不含媒体、字幕或识别文本')),
              ),
              if (_status != null) ...<Widget>[
                const SizedBox(height: 8),
                Text(
                  _status!,
                  key: const Key('feedbackStatus'),
                  style: TextStyle(
                    color: _sent ? StudioColors.successText : StudioColors.errorText,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: _sending ? null : () => Navigator.of(context).pop(),
          child: Text(context.ui('关闭')),
        ),
        FilledButton.icon(
          key: const Key('feedbackSendButton'),
          onPressed: _sending || length < FeedbackDraft.minMessageLength
              ? null
              : _send,
          icon: _sending
              ? const SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.send_outlined, size: 18),
          label: Text(_sending ? context.ui('提交中…') : context.ui('提交反馈')),
        ),
      ],
    );
  }
}

/// 弹出反馈窗口。[includeDiagnostics] 是「附带诊断信息」开关的初始值。
Future<void> showFeedbackDialog(
  BuildContext context, {
  required FeedbackCenter center,
  bool includeDiagnostics = true,
}) {
  return showDialog<void>(
    context: context,
    builder: (BuildContext context) => FeedbackDialog(
      center: center,
      includeDiagnostics: includeDiagnostics,
    ),
  );
}
