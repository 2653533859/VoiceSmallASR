/// Vimpo 1:1 像素级「翻译」专属设置面板（提示词、上下文全文参考与术语表）。
library;

import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:vsasr_app/src/translation/api_provider.dart';
import 'package:vsasr_app/src/settings/app_settings.dart';
import 'package:vsasr_app/src/ui/settings/settings_widgets.dart';
import 'package:vsasr_app/src/ui/theme/apple_glass.dart';
import 'package:vsasr_app/src/ui/theme/studio_theme.dart';

class VimpoTranslateSettingsView extends StatefulWidget {
  const VimpoTranslateSettingsView({
    super.key,
    this.repository,
    this.onTargetLanguageSaved,
  });

  final AppSettingsRepository? repository;
  final ValueChanged<String>? onTargetLanguageSaved;

  @override
  State<VimpoTranslateSettingsView> createState() => _VimpoTranslateSettingsViewState();
}

class _VimpoTranslateSettingsViewState extends State<VimpoTranslateSettingsView> {
  late final AppSettingsRepository _repo = widget.repository ?? AppSettingsRepository();
  String _targetLanguage = 'zh-CN';
  bool _enableContext = true;
  int _contextWindowSize = 15;
  TranslationReasoningEffort _reasoningEffort = TranslationReasoningEffort.off;
  int _maxConcurrency = kDefaultTranslationConcurrency;
  bool _autoGlossary = true;
  bool _saving = false;
  bool _saved = false;
  String? _saveError;
  Timer? _saveTimer;

  static const String _defaultPrompt =
      '你是一位精通口语与影视文化的专业字幕翻译家。请将以下台词翻译为符合语境、地道自然的中文，保留情绪、口吻与角色性格，严禁直译生搬硬套。';
  final TextEditingController _promptController = TextEditingController(text: _defaultPrompt);

  final TextEditingController _headersController = TextEditingController();
  final TextEditingController _templateController = TextEditingController();
  final TextEditingController _glossaryFromController = TextEditingController();
  final TextEditingController _glossaryToController = TextEditingController();
  final Map<String, String> _glossary = <String, String>{};

  @override
  void initState() {
    super.initState();
    _loadSettings();
  }

  @override
  void dispose() {
    if (_saveTimer?.isActive ?? false) {
      _saveTimer?.cancel();
      unawaited(_saveSettings());
    } else {
      _saveTimer?.cancel();
    }
    _promptController.dispose();
    _headersController.dispose();
    _templateController.dispose();
    _glossaryFromController.dispose();
    _glossaryToController.dispose();
    super.dispose();
  }

  void _scheduleAutoSave() {
    _saveTimer?.cancel();
    setState(() {
      _saving = true;
      _saved = false;
      _saveError = null;
    });
    _saveTimer = Timer(const Duration(milliseconds: 350), () {
      unawaited(_saveSettings());
    });
  }

  Future<void> _loadSettings() async {
    final settings = await _repo.loadTranslationApiSettings();
    final bool autoGlossary = await _repo.loadAutoGlossary();
    if (!mounted) return;
    setState(() {
      _targetLanguage = settings.targetLanguage.isNotEmpty ? settings.targetLanguage : 'zh-Hans';
      _contextWindowSize = settings.contextWindowSize > 0 ? settings.contextWindowSize : 15;
      _enableContext = settings.contextWindowSize > 0;
      _reasoningEffort = settings.reasoningEffort;
      _maxConcurrency = settings.maxConcurrency;
      _autoGlossary = autoGlossary;
      _headersController.text = settings.customHeaders;
      _templateController.text = settings.promptTemplate;
      if (settings.customPrompt.isNotEmpty) {
        _promptController.text = settings.customPrompt;
      }
      if (settings.glossary.isNotEmpty) {
        _glossary.clear();
        for (final line in settings.glossary.split('\n')) {
          final parts = line.split('=');
          if (parts.length == 2 && parts[0].trim().isNotEmpty) {
            _glossary[parts[0].trim()] = parts[1].trim();
          }
        }
      }
    });
  }
  Future<void> _saveSettings() async {
    final String promptText = _promptController.text;
    final String headersText = _headersController.text;
    final String templateText = _templateController.text;
    final String targetLanguage = _targetLanguage;
    final onTargetLanguageSaved = widget.onTargetLanguageSaved;
    final String glossaryText =
        _glossary.entries.map((e) => '${e.key}=${e.value}').join('\n');
    final int contextWindowSize = _enableContext ? _contextWindowSize : 0;
    final TranslationReasoningEffort reasoningEffort = _reasoningEffort;
    final int maxConcurrency = _maxConcurrency;
    final bool autoGlossary = _autoGlossary;

    final current = await _repo.loadTranslationApiSettings();
    final updated = TranslationApiSettings(
      endpoint: current.endpoint,
      model: current.model,
      targetLanguage: targetLanguage,
      glossary: glossaryText,
      contextWindowSize: contextWindowSize,
      // 未改动的默认文案不落成自定义提示词，否则「提示词模板 → 内置默认」
      // 的兜底分支永远走不到。
      customPrompt: promptText.trim() == _defaultPrompt ? '' : promptText,
      reasoningEffort: reasoningEffort,
      maxConcurrency: maxConcurrency,
      customHeaders: headersText,
      promptTemplate: templateText,
    );
    try {
      await _repo.saveTranslationApiSettings(updated);
    } on ArgumentError catch (error) {
      // 自定义请求头格式错误时保留现场，让用户改完再存，不写坏配置。
      if (mounted) {
        setState(() {
          _saving = false;
          _saved = false;
          _saveError = '${error.message}';
        });
      }
      return;
    }
    onTargetLanguageSaved?.call(targetLanguage);
    await _repo.saveAutoGlossary(autoGlossary);

    if (mounted) {
      setState(() {
        _saving = false;
        _saved = true;
        _saveError = null;
      });
    }
  }

  void _addGlossaryTerm() {
    final from = _glossaryFromController.text.trim();
    final to = _glossaryToController.text.trim();
    if (from.isEmpty || to.isEmpty) return;

    setState(() {
      _glossary[from] = to;
      _glossaryFromController.clear();
      _glossaryToController.clear();
    });
    _saveSettings();
  }

  void _removeGlossaryTerm(String key) {
    setState(() => _glossary.remove(key));
    _saveSettings();
  }

  @override
  Widget build(BuildContext context) {
    return SettingsCenteredBody(
      children: <Widget>[
          Row(
            children: <Widget>[
              Text(
                '翻译偏好',
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                  color: StudioColors.textPrimary,
                  letterSpacing: -0.4,
                ),
              ),
              const Spacer(),
              SettingsSaveStatusPill(
                saving: _saving,
                saved: _saved,
                errorText: _saveError,
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '语言和上下文仅用于下次翻译，不改变现有字幕。接收方在「翻译服务」中设置，发送前会再次确认。',
            style: TextStyle(fontSize: 12.5, color: StudioColors.warmTextQuaternary),
          ),
          const SizedBox(height: 24),

          // 分组 1: 目标语言与模式
          SettingsSectionHeader('基本选项'),
          SettingsCard(
            children: <Widget>[
              Row(
                children: <Widget>[
                  Text('翻译目标语言', style: TextStyle(fontSize: 13, color: StudioColors.textPrimary)),
                  const Spacer(),
                  AppleDropdown<String>(
                    value: _targetLanguage,
                    // 兼容旧版本保存的地区和文字代码，界面每种文字只显示一次。
                    items: [
                      DropdownMenuItem(value: _targetLanguage == 'zh-Hans' ? 'zh-Hans' : 'zh-CN', child: const Text('简体中文')),
                      DropdownMenuItem(value: _targetLanguage == 'zh-Hant' ? 'zh-Hant' : 'zh-TW', child: const Text('繁體中文')),
                      const DropdownMenuItem(value: 'en', child: Text('English')),
                      const DropdownMenuItem(value: 'ja', child: Text('日本語')),
                      const DropdownMenuItem(value: 'ko', child: Text('한국어')),
                      const DropdownMenuItem(value: 'yue', child: Text('粤语')),
                    ],
                    onChanged: (String? val) {
                      if (val != null) {
                        setState(() => _targetLanguage = val);
                        _saveSettings();
                      }
                    },
                  ),
                ],
              ),
              Divider(color: StudioColors.chromeFill, height: 20),
              Material(
                color: Colors.transparent,
                child: SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text('参考上下文', style: TextStyle(fontSize: 13, color: StudioColors.textPrimary)),
                  subtitle: Text('翻译时一并发送前后台词，帮助判断人名和代词。', style: TextStyle(fontSize: 11, color: StudioColors.warmTextFaint)),
                  value: _enableContext,
                  activeTrackColor: StudioColors.primary,
                  onChanged: (bool val) {
                    setState(() => _enableContext = val);
                    _saveSettings();
                  },
                ),
              ),
              if (_enableContext) ...<Widget>[
                const SizedBox(height: 8),
                Row(
                  children: <Widget>[
                    Text('参考范围', style: TextStyle(fontSize: 12, color: StudioColors.warmTextTertiary)),
                    const Spacer(),
                    Text('前后各 $_contextWindowSize 句', style: TextStyle(fontSize: 12, color: StudioColors.primary, fontWeight: FontWeight.w600)),
                  ],
                ),
                Slider(
                  value: _contextWindowSize.toDouble(),
                  min: 5,
                  max: 30,
                  divisions: 5,
                  activeColor: StudioColors.primary,
                  onChanged: (double v) =>
                      setState(() => _contextWindowSize = v.toInt()),
                  // 拖动过程频繁写安全存储很慢，松手才落盘。
                  onChangeEnd: (_) => _saveSettings(),
                ),
              ],
            ],
          ),
          const SizedBox(height: 12),
          SettingsDisclosure(
            key: const Key('advancedTranslationSettings'),
            title: '高级翻译选项',
            children: [
              SettingsCard(
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Text('思考强度', style: TextStyle(fontSize: 13, color: StudioColors.textPrimary)),
                      const Spacer(),
                      AppleDropdown<TranslationReasoningEffort>(
                        value: _reasoningEffort,
                        items: TranslationReasoningEffort.values
                            .map((e) => DropdownMenuItem<TranslationReasoningEffort>(
                                  value: e,
                                  child: Text(e.label),
                                ))
                            .toList(),
                        onChanged: (TranslationReasoningEffort? val) {
                          if (val != null) {
                            setState(() => _reasoningEffort = val);
                            _saveSettings();
                          }
                        },
                      ),
                    ],
                  ),
                  Text('仅在所选服务支持调节推理强度时生效。', style: TextStyle(fontSize: 11, color: StudioColors.warmTextFaint)),
                  const SizedBox(height: 8),
                  Row(
                    children: <Widget>[
                      Text('最高并发数', style: TextStyle(fontSize: 12, color: StudioColors.warmTextTertiary)),
                      const Spacer(),
                      Text('$_maxConcurrency 个并发请求', style: TextStyle(fontSize: 12, color: StudioColors.primary, fontWeight: FontWeight.w600)),
                    ],
                  ),
                  Slider(
                    value: _maxConcurrency.toDouble(),
                    min: 1,
                    max: 8,
                    divisions: 7,
                    activeColor: StudioColors.primary,
                    onChanged: (double v) => setState(() => _maxConcurrency = v.round()),
                    // 拖动过程频繁写安全存储很慢，松手才落盘。
                    onChangeEnd: (_) => _saveSettings(),
                  ),
                  Text('请求过于频繁时可调低并发数。', style: TextStyle(fontSize: 11, color: StudioColors.warmTextFaint)),
                ],
              ),
              const SizedBox(height: 20),

              SettingsSectionHeader('自定义翻译提示词'),
              SettingsCard(
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Text('系统提示词', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: StudioColors.warmTextSecondary)),
                      const Spacer(),
                      TextButton(
                        onPressed: () {
                          setState(() => _promptController.text = _defaultPrompt);
                          unawaited(_saveSettings());
                        },
                        child: Text('恢复默认', style: TextStyle(fontSize: 11, color: StudioColors.primary)),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _promptController,
                    onChanged: (_) => _scheduleAutoSave(),
                    maxLines: 4,
                    style: TextStyle(fontSize: 12.5, color: StudioColors.textPrimary, height: 1.4),
                    decoration: InputDecoration(
                      filled: true,
                      fillColor: StudioColors.chromeFill,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide(color: StudioColors.inputBorder)),
                      contentPadding: const EdgeInsets.all(12),
                    ),
                  ),
                  Divider(color: StudioColors.chromeFill, height: 20),
                  Text('提示词模板（%@ 代表目标语言）', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: StudioColors.warmTextSecondary)),
                  const SizedBox(height: 4),
                  Text('系统提示词留空时才会启用模板；两者都为空则用内置默认提示词。', style: TextStyle(fontSize: 11, color: StudioColors.warmTextFaint)),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _templateController,
                    onChanged: (_) => _scheduleAutoSave(),
                    maxLines: 3,
                    style: TextStyle(fontSize: 12.5, color: StudioColors.textPrimary, height: 1.4),
                    decoration: InputDecoration(
                      filled: true,
                      fillColor: StudioColors.chromeFill,
                      hintText: '例如：请把 %@ 台词翻译得口语自然。',
                      hintStyle: TextStyle(fontSize: 11, color: StudioColors.warmTextPlaceholder),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide(color: StudioColors.inputBorder)),
                      contentPadding: const EdgeInsets.all(12),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),

              SettingsSectionHeader('高级请求选项'),
              SettingsCard(
                children: <Widget>[
                  Text('自定义请求头（可选）', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: StudioColors.warmTextSecondary)),
                  const SizedBox(height: 4),
                  Text('每行填写一条请求头。同名字段会覆盖默认认证信息，内容与服务密钥一起保存。', style: TextStyle(fontSize: 11, color: StudioColors.warmTextFaint)),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _headersController,
                    onChanged: (_) => _scheduleAutoSave(),
                    maxLines: 3,
                    style: TextStyle(fontSize: 12.5, color: StudioColors.textPrimary, height: 1.4),
                    decoration: InputDecoration(
                      filled: true,
                      fillColor: StudioColors.chromeFill,
                      hintText: 'X-Org: team',
                      hintStyle: TextStyle(fontSize: 11, color: StudioColors.warmTextPlaceholder),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide(color: StudioColors.inputBorder)),
                      contentPadding: const EdgeInsets.all(12),
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 10),
          SettingsSectionHeader('术语表'),
          SettingsCard(
            children: <Widget>[
              Text(
                '指定人名、地名或专业词汇的译法。',
                style: TextStyle(fontSize: 11.5, color: StudioColors.warmTextFaint),
              ),
              const SizedBox(height: 12),
              Row(
                children: <Widget>[
                  Expanded(
                    child: TextField(
                      controller: _glossaryFromController,
                      style: TextStyle(fontSize: 12, color: StudioColors.textPrimary),
                      decoration: InputDecoration(
                        filled: true,
                        fillColor: StudioColors.chromeFill,
                        hintText: '原词，例如 Lighthouse',
                        hintStyle: TextStyle(fontSize: 11, color: StudioColors.warmTextPlaceholder),
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(StudioRadius.sm), borderSide: BorderSide(color: StudioColors.inputBorder)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text('→', style: TextStyle(color: StudioColors.warmTextFaint)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _glossaryToController,
                      style: TextStyle(fontSize: 12, color: StudioColors.textPrimary),
                      decoration: InputDecoration(
                        filled: true,
                        fillColor: StudioColors.chromeFill,
                        hintText: '译文，例如灯塔',
                        hintStyle: TextStyle(fontSize: 11, color: StudioColors.warmTextPlaceholder),
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(StudioRadius.sm), borderSide: BorderSide(color: StudioColors.inputBorder)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: StudioColors.chromeOutline,
                      foregroundColor: StudioColors.primary,
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                    ),
                    onPressed: _addGlossaryTerm,
                    child: const Text('添加'),
                  ),
                ],
              ),
              if (_glossary.isNotEmpty) ...<Widget>[
                const SizedBox(height: 12),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: _glossary.entries.map((entry) {
                    return Chip(
                      backgroundColor: StudioColors.chromeFill,
                      side: BorderSide(color: StudioColors.inputBorder, width: 0.8),
                      label: Text('${entry.key} → ${entry.value}', style: TextStyle(fontSize: 11, color: StudioColors.warmTextSecondary)),
                      deleteIcon: Icon(CupertinoIcons.xmark, size: 12, color: StudioColors.warmTextQuaternary),
                      onDeleted: () => _removeGlossaryTerm(entry.key),
                    );
                  }).toList(),
                ),
              ],
              Divider(color: StudioColors.chromeFill, height: 20),
              Material(
                color: Colors.transparent,
                child: SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text('自动学习新术语', style: TextStyle(fontSize: 13, color: StudioColors.textPrimary)),
                  subtitle: Text('翻译完成后，使用所选服务整理人名和术语，供后续影片复用。', style: TextStyle(fontSize: 11, color: StudioColors.warmTextFaint)),
                  value: _autoGlossary,
                  activeTrackColor: StudioColors.primary,
                  onChanged: (bool val) {
                    setState(() => _autoGlossary = val);
                    _saveSettings();
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),

      ],
    );
  }

}
