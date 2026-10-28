/// 模式切换胶囊栏（ModeSwitch Pill）：
/// 对齐 Vimpo 的「放映室 (Watch) ↔ 工作室 (Studio)」双模式交互规范，
/// 同时保留 VoiceSmallASR 的「实时字幕」模式与原有测试可发现标签。
library;
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:vsasr_app/src/ui/theme/studio_theme.dart';

/// 对齐 Vimpo 原版基于 Apple SwiftUI 的弹簧阻尼动画曲线 (response: 0.2s, dampingFraction: 0.85)。
class VimpoSpringCurve extends Curve {
  const VimpoSpringCurve({
    this.response = 0.2,
    this.dampingRatio = 0.85,
  });

  final double response;
  final double dampingRatio;

  @override
  double transformInternal(double t) {
    if (t <= 0.0) return 0.0;
    if (t >= 1.0) return 1.0;
    final double omegaN = 2 * math.pi / response;
    final double omegaD = omegaN * math.sqrt(1 - dampingRatio * dampingRatio);
    final double realT = t * 0.25;
    final double decay = math.exp(-dampingRatio * omegaN * realT);
    final double val = 1.0 -
        decay *
            (math.cos(omegaD * realT) +
                (dampingRatio * omegaN / omegaD) * math.sin(omegaD * realT));
    return val.clamp(0.0, 1.01);
  }
}

/// 顶部模式切换条目定义。
class ModeSwitchItem {
  const ModeSwitchItem({
    required this.modeLabel,
    required this.tagLabel,
    required this.icon,
    this.badge,
  });

  /// Vimpo 模式名称（如「放映室」、「工作室」）
  final String modeLabel;

  /// 原生/业务标签（如「视频播放」、「文件转写」），保持测试与语义兼容
  final String tagLabel;

  /// 对应图标
  final IconData icon;

  /// 可选提示标记或数量
  final String? badge;
}

/// 对齐 Vimpo 的胶囊分段模式切换器（ModeSwitch Pill）。
class ModeSwitchBar extends StatelessWidget {
  const ModeSwitchBar({
    super.key,
    required this.hasLive,
    required this.hasVideo,
  });

  final bool hasLive;
  final bool hasVideo;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 44,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      decoration: const BoxDecoration(
        color: StudioColors.surface,
        border: Border(
          bottom: BorderSide(color: StudioColors.border, width: 1),
        ),
      ),
      child: Center(
        child: Container(
          height: 36,
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            color: StudioColors.surfaceElevated,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: StudioColors.border, width: 0.8),
          ),
          child: TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.center,
            dividerColor: Colors.transparent,
            indicatorSize: TabBarIndicatorSize.tab,
            onTap: (int index) {
              final TabController? controller = DefaultTabController.maybeOf(context);
              controller?.animateTo(
                index,
                duration: const Duration(milliseconds: 200),
                curve: const VimpoSpringCurve(),
              );
            },
            indicator: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(15),
              boxShadow: const <BoxShadow>[
                BoxShadow(
                  color: Color(0x12000000),
                  blurRadius: 4,
                  offset: Offset(0, 1.5),
                ),
              ],
            ),
            labelPadding: const EdgeInsets.symmetric(horizontal: 14),
            labelColor: StudioColors.primary,
            unselectedLabelColor: StudioColors.textSecondary,
            tabs: <Widget>[
              // 工作室 / 文件转写
              const Tab(
                height: 30,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Icon(Icons.tune_rounded, size: 15),
                    SizedBox(width: 6),
                    Text(
                      '工作室',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.1,
                      ),
                    ),
                    SizedBox(width: 4),
                    Text(
                      '文件转写',
                      style: TextStyle(
                        fontSize: 11,
                        color: StudioColors.textMuted,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
              if (hasLive)
                const Tab(
                  height: 30,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Icon(Icons.mic_none_rounded, size: 15),
                      SizedBox(width: 6),
                      Text(
                        '实时字幕',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              if (hasVideo)
                const Tab(
                  height: 30,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Icon(Icons.play_circle_outline_rounded, size: 15),
                      SizedBox(width: 6),
                      Text(
                        '放映室',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.1,
                        ),
                      ),
                      SizedBox(width: 4),
                      Text(
                        '视频播放',
                        style: TextStyle(
                          fontSize: 11,
                          color: StudioColors.textMuted,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
