/// 首次启动的播放入口。Mac 的字幕帮助按需打开，其余入口保留分步引导。
///
/// 播放 → 本地字幕 → 翻译 → 影视库与工作室，每一步只讲"这是什么、去哪配"，
/// 不在引导里做重活——组件和模型都有各自的下载流程，引导只负责指路。
/// 「跳过」进入下一步，「开始使用」完成引导，下次不再出现。
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:vsasr_app/src/settings/ui_language.dart';
import 'package:vsasr_app/src/settings/ui_strings.dart';
import 'package:vsasr_app/src/ui/player/player_open_view.dart';
import 'package:vsasr_app/src/ui/theme/studio_theme.dart';

/// 单步引导的内容。
class OnboardingStepData {
  const OnboardingStepData({
    required this.icon,
    required this.title,
    required this.body,
    this.actionLabel,
    this.actionDestination,
  });

  final IconData icon;
  final String title;
  final String body;

  /// 可选的补充动作（如「打开下载页」）。为空时只有上一步/继续。
  final String? actionLabel;
  final String? actionDestination;
}

/// 引导页。完成后通过 [OnboardingPage.onFinished] 回到外壳。
class OnboardingPage extends StatefulWidget {
  const OnboardingPage({
    super.key,
    required this.onFinished,
    this.onOpenFile,
    this.onOpenUrl,
  });

  final VoidCallback? onOpenFile;
  final VoidCallback? onOpenUrl;

  /// 引导结束（完成或跳过）。
  final VoidCallback onFinished;

  @override
  State<OnboardingPage> createState() => _OnboardingPageState();
}

class _OnboardingPageState extends State<OnboardingPage> {
  int _index = 0;

  /// 步骤数固定，用来算「第 n 步」和「是不是最后一步」；文案本身在
  /// [_buildSteps] 里按当前语言现算，所以不能写成 static const 列表。
  static const int _stepCount = 4;

  List<OnboardingStepData> _buildSteps(AppStrings strings) {
    return <OnboardingStepData>[
      OnboardingStepData(
        icon: Icons.play_circle_outline,
        title: strings.ui('直接播放'),
        body: strings.ui(
          '打开本地影片即可播放，无需先导入影视库或下载模型。'
          '已有字幕文件？可以在播放器里直接导入。',
        ),
      ),
      OnboardingStepData(
        icon: Icons.graphic_eq_outlined,
        title: strings.ui('本地 AI 字幕'),
        body: strings.ui(
          '影片没有字幕时，可在播放器中选择「开始识别字幕」。'
          '首次使用需下载模型，之后即可在本机离线识别，音视频无需上传。',
        ),
        actionLabel: strings.ui('跳过，用到时再下载'),
      ),
      OnboardingStepData(
        icon: Icons.translate_outlined,
        title: strings.ui('字幕翻译'),
        body: strings.ui(
          '需要双语字幕时，可在设置中配置翻译服务。'
          '翻译时，字幕文本会发送给你选择的服务。无需配置翻译也能播放和识别字幕。',
        ),
      ),
      OnboardingStepData(
        icon: Icons.video_library_outlined,
        title: strings.ui('影视库与工作室'),
        body: strings.ui(
          '直接打开影片也会在本机缓存识别字幕和片段标记。'
          '重新打开同一文件即可复用。加入影视库后可集中管理影片。',
        ),
      ),
    ];
  }

  bool get _isLast => _index == _stepCount - 1;

  void _next() {
    if (_isLast) {
      widget.onFinished();
      return;
    }
    setState(() => _index += 1);
  }

  void _back() {
    if (_index == 0) return;
    setState(() => _index -= 1);
  }

  Future<void> _showCaptionGuide() async {
    final steps = _buildSteps(context.strings);
    final open = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        key: const Key('onboardingCaptionGuide'),
        scrollable: true,
        backgroundColor: StudioColors.surface,
        insetPadding: const EdgeInsets.all(16),
        title: Text(context.ui('本地 AI 字幕')),
        content: SizedBox(
          width: 390,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final step in [steps[1], steps[3], steps[2]]) ...[
                Row(
                  children: [
                    Icon(
                      step.icon,
                      color: StudioColors.primaryBright,
                      size: 17,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        step == steps[1] ? context.ui('离线识别') : step.title,
                        style: TextStyle(
                          color: StudioColors.textPrimary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    25,
                    4,
                    0,
                    step == steps[2] ? 0 : 16,
                  ),
                  child: Text(
                    step.body,
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.5,
                      color: StudioColors.textSecondary,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: Text(context.ui('关闭')),
          ),
          FilledButton(
            key: const Key('onboardingGuideOpen'),
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(context.ui('打开文件播放')),
          ),
        ],
      ),
    );
    if (mounted && open == true) widget.onOpenFile?.call();
  }

  @override
  Widget build(BuildContext context) {
    // 第一次启动即可播放，教程只在主动选择后继续。
    final file = widget.onOpenFile;
    final url = widget.onOpenUrl;
    if (_index == 0 && file != null && url != null) {
      return Scaffold(
        key: const Key('onboardingCard'),
        backgroundColor: StudioColors.background,
        body: SafeArea(
          child: CallbackShortcuts(
            bindings: {
              for (final mac in [true, false]) ...{
                SingleActivator(
                  LogicalKeyboardKey.keyO,
                  meta: mac,
                  control: !mac,
                ): file,
                SingleActivator(
                  LogicalKeyboardKey.keyO,
                  meta: mac,
                  control: !mac,
                  shift: true,
                ): url,
              },
            },
            child: Focus(
              child: PlayerOpenView(
                title: context.ui('欢迎使用 VoiceSmallASR'),
                onOpenLocal: file,
                onOpenStream: url,
                onLibrary: widget.onFinished,
                footer: TextButton.icon(
                  key: const Key('onboardingNext'),
                  onPressed: Platform.isMacOS ? _showCaptionGuide : _next,
                  icon: const Icon(Icons.graphic_eq_rounded, size: 16),
                  label: Text(context.ui('了解本地 AI 字幕')),
                ),
              ),
            ),
          ),
        ),
      );
    }
    final ThemeData theme = Theme.of(context);
    final List<OnboardingStepData> steps = _buildSteps(context.strings);
    final OnboardingStepData step = steps[_index];
    final size = MediaQuery.sizeOf(context);
    final compact = size.width < 520 || size.height < 520;
    return Scaffold(
      backgroundColor: StudioColors.background,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Card(
              key: const Key('onboardingCard'),
              margin: EdgeInsets.all(compact ? 12 : 24),
              child: Padding(
                padding: EdgeInsets.all(compact ? 16 : 28),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    // 说明可单独滚动，窄窗或大字体下也能直接操作底部按钮。
                    Flexible(
                      child: SingleChildScrollView(
                        key: Key('onboardingContent-$_index'),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Text(
                              context.ui('欢迎使用 VoiceSmallASR'),
                              key: const Key('onboardingWelcome'),
                              style: theme.textTheme.headlineSmall?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              context.ui('第 %1 步，共 %2 步：%3', <Object>[
                                _index + 1,
                                _stepCount,
                                step.title,
                              ]),
                              key: const Key('onboardingStepIndicator'),
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(height: 20),
                            Icon(
                              step.icon,
                              size: 40,
                              color: theme.colorScheme.primary,
                            ),
                            const SizedBox(height: 12),
                            Text(
                              step.title,
                              key: Key('onboardingTitle-$_index'),
                              style: theme.textTheme.titleLarge?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              step.body,
                              key: Key('onboardingBody-$_index'),
                              style: theme.textTheme.bodyMedium,
                            ),
                          ],
                        ),
                      ),
                    ),
                    SizedBox(height: compact ? 12 : 24),
                    // 右侧按钮放进可换行的 Wrap：英文文案比中文长，
                    // Row + Spacer 会把按钮挤出卡片，挤出去之后连点都点不到。
                    Row(
                      children: <Widget>[
                        if (_index > 0)
                          TextButton(
                            key: const Key('onboardingBack'),
                            onPressed: _back,
                            child: Text(context.ui('上一步')),
                          ),
                        Expanded(
                          child: Wrap(
                            alignment: WrapAlignment.end,
                            spacing: 8,
                            runSpacing: 8,
                            children: <Widget>[
                              if (step.actionLabel != null)
                                TextButton(
                                  key: const Key('onboardingSkipAction'),
                                  onPressed: _next,
                                  child: Text(step.actionLabel!),
                                ),
                              FilledButton(
                                key: const Key('onboardingNext'),
                                onPressed: _next,
                                child: Text(
                                  _isLast
                                      ? context.ui('开始使用')
                                      : context.ui('继续'),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
