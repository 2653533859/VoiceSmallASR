/// 第三方翻译服务的数据发送提示。
library;

import 'package:flutter/material.dart';
import 'package:vsasr_app/src/translation/api_provider.dart';
import 'package:vsasr_app/src/ui/subtitle_labels.dart';

/// 在线翻译前告知接收方、发送范围和将被更新的译文。
Future<bool> confirmThirdPartyTranslation(
  BuildContext context, {
  TranslationApiSettings? settings,
  int? sentence,
  int? count,
  int? importFiles,
  String? title,
  String? targetLanguage,
  bool batch = false,
  bool replacing = false,
  bool saveToLibrary = false,
}) async {
  final uri = Uri.tryParse(settings?.endpoint.trim() ?? '');
  // 只显示主机与非标准端口，避免把密钥、路径或查询参数带进确认框。
  final recipient = uri == null || uri.host.isEmpty
      ? '已配置的第三方翻译服务'
      : '${uri.host}${uri.hasPort ? ':${uri.port}' : ''}';
  final label = translationTargetLabel(
    targetLanguage ?? settings?.targetLanguage ?? '',
  );
  final window = settings?.contextWindowSize ?? 0;
  final importing = importFiles != null;
  final multi = (importFiles ?? 0) > 1;
  final grouped = importing || batch;
  final lines = <String>[
    if (multi)
      '本次导入的 $importFiles 个文件中，只发送未命中缓存的非中文字幕。'
    else if (importing && title != null)
      '《$title》',
    if (sentence != null)
      '将发送第 $sentence 句${window > 0 ? '和前后各最多 ${window.clamp(0, 5)} 句原文作为上下文' : '，不附加上下文'}。只更新第 $sentence 句的译文。'
    else ...[
      if (count != null)
        '${multi ? '当前文件' : '将发送'} $count 句原文。${replacing ? '全部成功后替换当前文稿的全部译文。' : ''}'
      else if (batch)
        '仅发送本轮待翻译的字幕原文。'
      else
        '将发送待翻译的字幕原文。',
      '${grouped ? '每批最多 20 句' : '首批 1 句，之后每批最多 8 句'}，'
          '${window > 0 ? '附前后各最多 $window 句原文作为上下文' : '不附加上下文'}。',
    ],
    if (settings != null)
      '包含语言信息和翻译提示词${settings.glossary.trim().isEmpty ? '' : '、已配置的术语表'}。不发送音视频、文件名或时间码。',
    if (saveToLibrary) '译文写入影视库，已有同名译轨将被替换。',
    if (importing || batch) '取消翻译仍会保留本机识别的原文。',
  ];
  final bool? confirmed = await showDialog<bool>(
    context: context,
    builder: (BuildContext context) => AlertDialog(
      title: Text(replacing ? '重新翻译字幕？' : '发送字幕到第三方服务？'),
      constraints: const BoxConstraints(maxWidth: 440),
      scrollable: true,
      content: settings == null
          ? const Text('翻译时，字幕文本会发送到你配置的第三方翻译服务。请确认你已了解并接受该服务商的隐私政策和数据处理方式。')
          : Text('接收方  $recipient\n目标语言  $label\n\n${lines.join('\n')}'),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(importing ? '只保留原文' : '取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(
            replacing ? (sentence == null ? '重新翻译全文' : '重新翻译本句') : '继续翻译',
          ),
        ),
      ],
    ),
  );
  return confirmed ?? false;
}
