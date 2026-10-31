/// 首次启动的四步引导，对应 Vimpo 的 `OnboardingView`。
///
/// 资料库 → 组件 → 转写 → 翻译，每一步只讲"这是什么、去哪配"，
/// 不在引导里做重活——组件和模型都有各自的下载流程，引导只负责指路。
/// 「跳过」与「开始使用」效果相同：写完成标记，下次不再出现。
library;

import 'package:flutter/material.dart';
import 'package:vsasr_app/src/settings/ui_language.dart';
import 'package:vsasr_app/src/settings/ui_strings.dart';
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
  const OnboardingPage({super.key, required this.onFinished});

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
        icon: Icons.video_library_outlined,
        title: strings.ui('资料库'),
        body: strings.ui(
          '影片和字幕以普通文件存放在资料库文件夹中，'
          '视频、封面、字幕和条目信息都是你能直接看到的文件。',
        ),
      ),
      OnboardingStepData(
        icon: Icons.build_outlined,
        title: strings.ui('组件'),
        body: strings.ui(
          '以下组件需要下载一次，之后都在本机运行：\n'
          '· yt-dlp —— 解析和下载视频\n'
          '· ffmpeg —— 合并音视频、导出字幕视频',
        ),
        actionLabel: strings.ui('跳过，用到时再下载'),
      ),
      OnboardingStepData(
        icon: Icons.graphic_eq_outlined,
        title: strings.ui('转写'),
        body: strings.ui(
          '使用本地模型转写字幕。模型下载后会缓存在本机，'
          '识别全程离线；SenseVoice 默认，Whisper 可选。',
        ),
      ),
      OnboardingStepData(
        icon: Icons.translate_outlined,
        title: strings.ui('翻译'),
        body: strings.ui(
          '使用你自己的 LLM 接口翻译字幕。'
          '在设置的「翻译」里填 API 地址、模型名和 Key 即可；不配置也不影响识别。',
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

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final List<OnboardingStepData> steps = _buildSteps(context.strings);
    final OnboardingStepData step = steps[_index];
    return Scaffold(
      backgroundColor: StudioColors.background,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Card(
              key: const Key('onboardingCard'),
              margin: const EdgeInsets.all(24),
              child: Padding(
                padding: const EdgeInsets.all(28),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Text(
                      context.ui('欢迎使用本应用'),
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
                    Icon(step.icon, size: 40, color: theme.colorScheme.primary),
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
                    const SizedBox(height: 24),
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
