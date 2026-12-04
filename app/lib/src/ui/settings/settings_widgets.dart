/// 设置中心共享的基础视觉组件与居中限宽容器。
library;

import 'package:flutter/cupertino.dart';
import 'package:vsasr_app/src/ui/app.dart';
import 'package:vsasr_app/src/ui/theme/apple_glass.dart';
import 'package:vsasr_app/src/ui/theme/studio_theme.dart';

/// 设置页统一最大内容宽度，避免宽屏桌面端输入框无限拉伸。
const double kSettingsMaxWidth = 720;

/// 居中限宽滚动容器。
class SettingsCenteredBody extends StatelessWidget {
  const SettingsCenteredBody({
    super.key,
    required this.children,
    this.padding = const EdgeInsets.fromLTRB(28, 20, 28, 36),
  });

  final List<Widget> children;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    AppThemeScope.maybeOf(context);
    return Align(
      alignment: Alignment.topCenter,
      child: SingleChildScrollView(
        padding: padding,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: kSettingsMaxWidth),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: children,
          ),
        ),
      ),
    );
  }
}

/// 分组小标题。
class SettingsSectionHeader extends StatelessWidget {
  const SettingsSectionHeader(this.title, {super.key});

  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Text(
        title,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: StudioColors.warmTextTertiary,
        ),
      ),
    );
  }
}

/// 统一设置分组卡片。
class SettingsCard extends StatelessWidget {
  const SettingsCard({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    AppThemeScope.maybeOf(context);
    return AppleGlassSurface(
      borderRadius: BorderRadius.circular(StudioRadius.md),
      padding: const EdgeInsets.all(16),
      blurSigma: 0,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
  }
}

/// 自动保存状态小药丸。
class SettingsSaveStatusPill extends StatelessWidget {
  const SettingsSaveStatusPill({
    super.key,
    this.saving = false,
    this.saved = false,
    this.errorText,
  });

  final bool saving;
  final bool saved;
  final String? errorText;

  @override
  Widget build(BuildContext context) {
    if (errorText != null && errorText!.isNotEmpty) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: StudioColors.errorSubtle,
          borderRadius: BorderRadius.circular(StudioRadius.md),
          border: Border.all(color: StudioColors.error.withValues(alpha: 0.35)),
        ),
        child: Text(
          errorText!,
          style: TextStyle(fontSize: 11, color: StudioColors.errorText),
        ),
      );
    }
    if (!saving && !saved) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: StudioColors.primary.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(StudioRadius.md),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(
            saving ? CupertinoIcons.arrow_2_circlepath : CupertinoIcons.checkmark_circle,
            size: 13,
            color: StudioColors.primary,
          ),
          const SizedBox(width: 4),
          Text(
            saving ? '正在保存…' : '已自动保存',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: StudioColors.primary,
            ),
          ),
        ],
      ),
    );
  }
}
