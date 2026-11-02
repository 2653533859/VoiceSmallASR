/// Vimpo 1:1 像素级「翻译」专属设置面板（提示词、上下文全文参考与术语表）。
library;

import 'package:flutter/material.dart';
import 'package:vsasr_app/src/translation/api_provider.dart';
import 'package:vsasr_app/src/settings/app_settings.dart';
import 'package:vsasr_app/src/ui/theme/studio_theme.dart';

class VimpoTranslateSettingsView extends StatefulWidget {
  const VimpoTranslateSettingsView({
    super.key,
    this.repository,
  });

  final AppSettingsRepository? repository;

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

  static const String _defaultPrompt =
      '你是一位精通口语与影视文化的专业字幕翻译家。请将以下台词翻译为符合语境、地道自然的中文，保留情绪、口吻与角色性格，严禁直译生搬硬套。';
  final TextEditingController _promptController = TextEditingController(text: _defaultPrompt);

  final TextEditingController _headersController = TextEditingController();
  final TextEditingController _templateController = TextEditingController();
  final TextEditingController _glossaryFromController = TextEditingController();
  final TextEditingController _glossaryToController = TextEditingController();
  final Map<String, String> _glossary = <String, String>{
    'NTR': '戴绿帽',
    'CA': '空姐',
    'SenseVoice': 'SenseVoice',
  };

  @override
  void initState() {
    super.initState();
    _loadSettings();
  }

  @override
  void dispose() {
    _promptController.dispose();
    _headersController.dispose();
    _templateController.dispose();
    _glossaryFromController.dispose();
    _glossaryToController.dispose();
    super.dispose();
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
    final current = await _repo.loadTranslationApiSettings();
    final updated = TranslationApiSettings(
      endpoint: current.endpoint,
      model: current.model,
      targetLanguage: _targetLanguage,
      glossary: _glossary.entries.map((e) => '${e.key}=${e.value}').join('\n'),
      contextWindowSize: _enableContext ? _contextWindowSize : 0,
      // 未改动的默认文案不落成自定义提示词，否则「提示词模板 → 内置默认」
      // 的兜底分支永远走不到。
      customPrompt: _promptController.text.trim() == _defaultPrompt
          ? ''
          : _promptController.text,
      reasoningEffort: _reasoningEffort,
      maxConcurrency: _maxConcurrency,
      customHeaders: _headersController.text,
      promptTemplate: _templateController.text,
    );
    try {
      await _repo.saveTranslationApiSettings(updated);
    } on ArgumentError catch (error) {
      // 自定义请求头格式错误时保留现场，让用户改完再存，不写坏配置。
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('保存失败：${error.message}')),
        );
      }
      return;
    }
    await _repo.saveAutoGlossary(_autoGlossary);

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('翻译配置与提示词已保存')),
      );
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
    return Container(
      color: StudioColors.background,
      child: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
        children: <Widget>[
          Text(
            '翻译',
            style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w700,
              color: StudioColors.textPrimary,
              letterSpacing: -0.4,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '对齐 Vimpo 智能断句与全篇上下文机制，借助提示词让大模型理解剧情脉络，大幅消除口语翻译的代词混淆与错位。',
            style: TextStyle(fontSize: 12.5, color: StudioColors.warmTextQuaternary),
          ),
          const SizedBox(height: 24),

          // 分组 1: 目标语言与模式
          _buildGroupHeader('基本选项'),
          _buildSettingsCard(
            children: <Widget>[
              Row(
                children: <Widget>[
                  Text('翻译目标语言', style: TextStyle(fontSize: 13, color: StudioColors.textPrimary)),
                  const Spacer(),
                  DropdownButton<String>(
                    value: _targetLanguage,
                    dropdownColor: StudioColors.chromeCard,
                    underline: const SizedBox.shrink(),
                    style: TextStyle(fontSize: 12, color: StudioColors.warmTextSecondary),
                    items: const <Map<String, String>>[
                      <String, String>{'code': 'zh-CN', 'label': '简体中文 (zh-CN)'},
                      <String, String>{'code': 'zh-Hans', 'label': '简体中文 (zh-Hans)'},
                      <String, String>{'code': 'zh-TW', 'label': '繁體中文 (zh-TW)'},
                      <String, String>{'code': 'zh-Hant', 'label': '繁體中文 (zh-Hant)'},
                      <String, String>{'code': 'en', 'label': 'English'},
                      <String, String>{'code': 'ja', 'label': '日本語'},
                    ].map((m) => DropdownMenuItem<String>(value: m['code']!, child: Text(m['label']!))).toList(),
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
                  title: Text('联系上下全文翻译 (Full-Context)', style: TextStyle(fontSize: 13, color: StudioColors.textPrimary)),
                  subtitle: Text('翻译当前字幕批次时自动注入前后台词，大幅提升代词（你/他/她）与前后呼应的连贯性', style: TextStyle(fontSize: 11, color: StudioColors.warmTextFaint)),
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
                    Text('上下文参考窗口', style: TextStyle(fontSize: 12, color: StudioColors.warmTextTertiary)),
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
              Divider(color: StudioColors.chromeFill, height: 20),
              Row(
                children: <Widget>[
                  Text('思考强度', style: TextStyle(fontSize: 13, color: StudioColors.textPrimary)),
                  const Spacer(),
                  DropdownButton<TranslationReasoningEffort>(
                    value: _reasoningEffort,
                    dropdownColor: StudioColors.chromeCard,
                    underline: const SizedBox.shrink(),
                    style: TextStyle(fontSize: 12, color: StudioColors.warmTextSecondary),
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
              Text('仅对支持 reasoning_effort 的模型生效，默认关闭。', style: TextStyle(fontSize: 11, color: StudioColors.warmTextFaint)),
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
              Text('遇到「请求过于频繁」(429) 时调低最高并发数。', style: TextStyle(fontSize: 11, color: StudioColors.warmTextFaint)),
            ],
          ),
          const SizedBox(height: 20),

          // 分组 2: 自定义 Prompt 提示词
          _buildGroupHeader('智能翻译提示词 (Prompt Template)'),
          _buildSettingsCard(
            children: <Widget>[
              Row(
                children: <Widget>[
                  Text('系统提示词', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: StudioColors.warmTextSecondary)),
                  const Spacer(),
                  TextButton(
                    onPressed: () => setState(() => _promptController.text = _defaultPrompt),
                    child: Text('恢复默认 Prompt', style: TextStyle(fontSize: 11, color: StudioColors.primary)),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _promptController,
                maxLines: 4,
                style: TextStyle(fontSize: 12.5, color: StudioColors.textPrimary, height: 1.4),
                decoration: InputDecoration(
                  filled: true,
                  fillColor: StudioColors.chromeFill,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide(color: StudioColors.inputBorder)),
                  contentPadding: const EdgeInsets.all(12),
                ),
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: StudioColors.primary,
                    foregroundColor: StudioColors.onPrimary,
                    visualDensity: VisualDensity.compact,
                  ),
                  onPressed: _saveSettings,
                  icon: const Icon(Icons.check, size: 14),
                  label: const Text('保存提示词', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                ),
              ),
              Divider(color: StudioColors.chromeFill, height: 20),
              Text('提示词模板（%@ 代表目标语言）', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: StudioColors.warmTextSecondary)),
              const SizedBox(height: 4),
              Text('系统提示词留空时才会启用模板；两者都为空则用内置默认提示词。', style: TextStyle(fontSize: 11, color: StudioColors.warmTextFaint)),
              const SizedBox(height: 8),
              TextField(
                controller: _templateController,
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
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: StudioColors.primary,
                    foregroundColor: StudioColors.onPrimary,
                    visualDensity: VisualDensity.compact,
                  ),
                  onPressed: _saveSettings,
                  icon: const Icon(Icons.check, size: 14),
                  label: const Text('保存模板', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),

          // 分组 3: 术语表 (Glossary)
          _buildGroupHeader('固定专有名词术语表 (Glossary)'),
          _buildSettingsCard(
            children: <Widget>[
              Text(
                '锁定人名、术语或特定俚语，强制翻译为指定内容：',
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
                        hintText: '原词 (如 NTR)',
                        hintStyle: TextStyle(fontSize: 11, color: StudioColors.warmTextPlaceholder),
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: BorderSide(color: StudioColors.inputBorder)),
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
                        hintText: '译词 (如 戴绿帽)',
                        hintStyle: TextStyle(fontSize: 11, color: StudioColors.warmTextPlaceholder),
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: BorderSide(color: StudioColors.inputBorder)),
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
                      deleteIcon: Icon(Icons.close, size: 12, color: StudioColors.warmTextQuaternary),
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
                  subtitle: Text('视频翻译完成后，用 AI 从字幕里抽取人名、术语与俚语译法，自动并入上面的术语表，后续视频直接沿用', style: TextStyle(fontSize: 11, color: StudioColors.warmTextFaint)),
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

          // 分组 4: 高级请求选项
          _buildGroupHeader('高级请求选项'),
          _buildSettingsCard(
            children: <Widget>[
              Text('自定义请求头（可选）', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: StudioColors.warmTextSecondary)),
              const SizedBox(height: 4),
              Text('每行一条「名称: 值」，例如 X-Org: team。同名会覆盖默认认证头；内容随 API Key 一起存入安全存储。', style: TextStyle(fontSize: 11, color: StudioColors.warmTextFaint)),
              const SizedBox(height: 8),
              TextField(
                controller: _headersController,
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
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: StudioColors.primary,
                    foregroundColor: StudioColors.onPrimary,
                    visualDensity: VisualDensity.compact,
                  ),
                  onPressed: _saveSettings,
                  icon: const Icon(Icons.check, size: 14),
                  label: const Text('保存请求头', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 24),

          Align(
            alignment: Alignment.centerRight,
            child: FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: StudioColors.primary,
                foregroundColor: StudioColors.onPrimary,
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
              ),
              icon: const Icon(Icons.check_rounded, size: 16),
              label: const Text('保存翻译设置', style: TextStyle(fontWeight: FontWeight.w700)),
              onPressed: _saveSettings,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildGroupHeader(String title) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8, left: 4),
      child: Text(
        title,
        style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: StudioColors.warmTextQuaternary, letterSpacing: 0.3),
      ),
    );
  }

  Widget _buildSettingsCard({required List<Widget> children}) {
    return Container(
      decoration: BoxDecoration(
        color: StudioColors.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: StudioColors.chromeFill, width: 0.8),
      ),
      padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
    );
  }
}
