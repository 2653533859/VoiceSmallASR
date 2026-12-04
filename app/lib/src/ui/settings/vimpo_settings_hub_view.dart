/// 统一设置中心：内部分段页签（通用 / 语音识别 / AI 服务 / 翻译）。
library;

import 'package:flutter/cupertino.dart';
import 'package:vsasr_app/src/settings/app_settings.dart';
import 'package:vsasr_app/src/settings/ui_language.dart';
import 'package:vsasr_app/src/ui/settings/settings_widgets.dart';
import 'package:vsasr_app/src/ui/settings/vimpo_ai_settings_view.dart';
import 'package:vsasr_app/src/ui/settings/vimpo_general_settings_view.dart';
import 'package:vsasr_app/src/ui/settings/vimpo_speech_settings_view.dart';
import 'package:vsasr_app/src/ui/settings/vimpo_translate_settings_view.dart';
import 'package:vsasr_app/src/ui/app.dart';
import 'package:vsasr_app/src/ui/theme/apple_glass.dart';
import 'package:vsasr_app/src/ui/theme/studio_theme.dart';
import 'package:vsasr_app/src/ui/transcribe_controller.dart';

enum VimpoSettingsTab {
  general('通用', CupertinoIcons.slider_horizontal_3),
  speech('语音识别', CupertinoIcons.waveform),
  ai('AI 服务', CupertinoIcons.sparkles),
  translate('翻译', CupertinoIcons.globe);

  const VimpoSettingsTab(this.label, this.icon);
  final String label;
  final IconData icon;
}

class VimpoSettingsHubView extends StatefulWidget {
  const VimpoSettingsHubView({
    super.key,
    required this.controller,
    this.repository,
    this.initialTab = VimpoSettingsTab.general,
    this.currentLibraryPath,
    this.currentVersion = '',
    this.uiLanguage = UiLanguage.system,
    this.onUiLanguageChanged,
    this.onSwitchLibrary,
    this.onCreateLibrary,
  });

  final TranscribeController controller;
  final AppSettingsRepository? repository;
  final VimpoSettingsTab initialTab;
  final String? currentLibraryPath;
  final String currentVersion;
  final UiLanguage uiLanguage;
  final ValueChanged<UiLanguage>? onUiLanguageChanged;
  final VoidCallback? onSwitchLibrary;
  final VoidCallback? onCreateLibrary;

  @override
  State<VimpoSettingsHubView> createState() => _VimpoSettingsHubViewState();
}

class _VimpoSettingsHubViewState extends State<VimpoSettingsHubView> {
  late VimpoSettingsTab _tab = widget.initialTab;

  @override
  Widget build(BuildContext context) {
    AppThemeScope.maybeOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        // 顶部居中分段页签栏（Apple Glass 磨砂顶栏）
        AppleGlassSurface(
          borderRadius: BorderRadius.zero,
          blurSigma: 24,
          border: Border(
            bottom: BorderSide(color: StudioColors.glassBorder, width: 0.8),
          ),
          padding: const EdgeInsets.fromLTRB(28, 14, 28, 12),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: kSettingsMaxWidth),
              child: Row(
                children: <Widget>[
                  Text(
                    '设置',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: StudioColors.textPrimary,
                    ),
                  ),
                  const SizedBox(width: 20),
                  Expanded(
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Container(
                        padding: const EdgeInsets.all(3),
                        decoration: BoxDecoration(
                          color: StudioColors.glassSurface,
                          borderRadius: BorderRadius.circular(StudioRadius.xl),
                          border: Border.all(
                            color: StudioColors.glassBorder,
                            width: 0.8,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: VimpoSettingsTab.values.map((VimpoSettingsTab tab) {
                            final bool selected = _tab == tab;
                            return Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 2),
                              child: AppleInteractiveSurface(
                                key: Key('settingsTab_${tab.name}'),
                                borderRadius: BorderRadius.circular(StudioRadius.md),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 6,
                                ),
                                selected: selected,
                                selectedColor:
                                    StudioColors.primary.withValues(alpha: 0.16),
                                selectedBorder: Border.all(
                                  color: StudioColors.primary.withValues(alpha: 0.3),
                                  width: 0.8,
                                ),
                                onTap: () => setState(() => _tab = tab),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: <Widget>[
                                    Icon(
                                      tab.icon,
                                      size: 14,
                                      color: selected
                                          ? StudioColors.primary
                                          : StudioColors.warmTextTertiary,
                                    ),
                                    const SizedBox(width: 6),
                                    Text(
                                      tab.label,
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: selected
                                            ? FontWeight.w700
                                            : FontWeight.w500,
                                        color: selected
                                            ? StudioColors.primary
                                            : StudioColors.textSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          }).toList(),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        Expanded(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 200),
            reverseDuration: Duration.zero,
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            transitionBuilder: (Widget child, Animation<double> anim) {
              return FadeTransition(
                opacity: anim,
                child: SlideTransition(
                  position: Tween<Offset>(
                    begin: const Offset(0, 0.015),
                    end: Offset.zero,
                  ).animate(anim),
                  child: child,
                ),
              );
            },
            child: KeyedSubtree(
              key: ValueKey<VimpoSettingsTab>(_tab),
              child: switch (_tab) {
                VimpoSettingsTab.general => VimpoGeneralSettingsView(
                    currentLibraryPath: widget.currentLibraryPath ?? '',
                    currentVersion: widget.currentVersion,
                    repository: widget.repository,
                    uiLanguage: widget.uiLanguage,
                    onUiLanguageChanged: widget.onUiLanguageChanged,
                    onSwitchLibrary: widget.onSwitchLibrary,
                    onCreateLibrary: widget.onCreateLibrary,
                  ),
                VimpoSettingsTab.speech => VimpoSpeechSettingsView(
                    controller: widget.controller,
                    repository: widget.repository,
                  ),
                VimpoSettingsTab.ai => VimpoAiSettingsView(
                    repository: widget.repository,
                  ),
                VimpoSettingsTab.translate => VimpoTranslateSettingsView(
                    repository: widget.repository,
                  ),
              },
            ),
          ),
        ),
      ],
    );
  }
}
