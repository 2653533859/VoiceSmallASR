/// 统一设置中心：内部分段页签（通用 / 本机识别 / 翻译服务 / 翻译偏好）。
library;

import 'package:flutter/cupertino.dart';
import 'package:vsasr_app/src/settings/app_settings.dart';
import 'package:vsasr_app/src/settings/ui_language.dart';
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
  speech('本机识别', CupertinoIcons.waveform),
  ai('翻译服务', CupertinoIcons.link),
  translate('翻译偏好', CupertinoIcons.globe);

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
    this.onTargetLanguageSaved,
    this.onManageSubtitleCache,
    this.onDirectThumbnailsChanged,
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
  final ValueChanged<String>? onTargetLanguageSaved;
  final VoidCallback? onManageSubtitleCache;
  final ValueChanged<bool>? onDirectThumbnailsChanged;
  final VoidCallback? onSwitchLibrary;
  final VoidCallback? onCreateLibrary;

  @override
  State<VimpoSettingsHubView> createState() => VimpoSettingsHubViewState();
}

class VimpoSettingsHubViewState extends State<VimpoSettingsHubView> {
  late VimpoSettingsTab _tab = widget.initialTab;
  final _modelHeader = GlobalKey();

  void showModels() {
    if (_tab != VimpoSettingsTab.speech) {
      setState(() => _tab = VimpoSettingsTab.speech);
      return;
    }
    final header = _modelHeader.currentContext;
    if (header != null) {
      Scrollable.maybeOf(header)?.position.animateTo(
        0,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    AppThemeScope.maybeOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Container(
          decoration: BoxDecoration(
            color: StudioColors.chromePanel,
            border: Border(
              bottom: BorderSide(color: StudioColors.glassBorder, width: .8),
            ),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: Center(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final tab in VimpoSettingsTab.values)
                    AppleInteractiveSurface(
                      key: Key('settingsTab_${tab.name}'),
                      borderRadius: BorderRadius.circular(7),
                      selected: _tab == tab,
                      selectedColor: StudioColors.textPrimary.withValues(
                        alpha: .10,
                      ),
                      padding: EdgeInsets.symmetric(
                        vertical: 6,
                        horizontal: MediaQuery.sizeOf(context).width < 360
                            ? 9
                            : 14,
                      ),
                      onTap: () => setState(() => _tab = tab),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            tab.icon,
                            size: 20,
                            color: _tab == tab
                                ? StudioColors.primaryBright
                                : StudioColors.textSecondary,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            tab.label,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: _tab == tab
                                  ? FontWeight.w600
                                  : FontWeight.w400,
                              color: _tab == tab
                                  ? StudioColors.textPrimary
                                  : StudioColors.textSecondary,
                            ),
                          ),
                        ],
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
            // 数值滑块的浮层随当前标签一起切换，避免留在弹窗外的读屏树中。
            child: Overlay.wrap(
              key: ValueKey<VimpoSettingsTab>(_tab),
              clipBehavior: Clip.none,
              child: switch (_tab) {
                VimpoSettingsTab.general => VimpoGeneralSettingsView(
                  currentLibraryPath: widget.currentLibraryPath ?? '',
                  currentVersion: widget.currentVersion,
                  repository: widget.repository,
                  uiLanguage: widget.uiLanguage,
                  onUiLanguageChanged: widget.onUiLanguageChanged,
                  onSwitchLibrary: widget.onSwitchLibrary,
                  onCreateLibrary: widget.onCreateLibrary,
                  onDirectThumbnailsChanged: widget.onDirectThumbnailsChanged,
                ),
                VimpoSettingsTab.speech => VimpoSpeechSettingsView(
                  headerKey: _modelHeader,
                  controller: widget.controller,
                  repository: widget.repository,
                  onManageSubtitleCache: widget.onManageSubtitleCache,
                ),
                VimpoSettingsTab.ai => VimpoAiSettingsView(
                  repository: widget.repository,
                ),
                VimpoSettingsTab.translate => VimpoTranslateSettingsView(
                  repository: widget.repository,
                  onTargetLanguageSaved: widget.onTargetLanguageSaved,
                ),
              },
            ),
          ),
        ),
      ],
    );
  }
}
