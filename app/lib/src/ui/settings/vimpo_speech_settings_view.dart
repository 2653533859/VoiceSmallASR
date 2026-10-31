/// Vimpo 1:1 像素级「语音识别」专属设置面板。
library;

import 'package:flutter/material.dart';
import 'package:vsasr_app/src/asr/asr_config.dart';
import 'package:vsasr_app/src/settings/app_settings.dart';
import 'package:vsasr_app/src/settings/asr_model_picker.dart';
import 'package:vsasr_app/src/ui/transcribe_controller.dart';

class VimpoSpeechSettingsView extends StatefulWidget {
  const VimpoSpeechSettingsView({
    super.key,
    required this.controller,
    this.repository,
  });

  final TranscribeController controller;
  final AppSettingsRepository? repository;

  @override
  State<VimpoSpeechSettingsView> createState() => _VimpoSpeechSettingsViewState();
}

class _VimpoSpeechSettingsViewState extends State<VimpoSpeechSettingsView> {
  late final AppSettingsRepository _repo = widget.repository ?? AppSettingsRepository();
  late String _language = widget.controller.language;
  late int _threads = widget.controller.config.numThreads;
  late double _vadThreshold = widget.controller.config.vad.threshold;
  late bool _lowVolumePreset = false;
  bool _isDownloading = false;
  String _selectedSource = 'GitHub 官方源';

  @override
  void initState() {
    super.initState();
    _loadSettings();
  }

  Future<void> _loadSettings() async {
    final AsrConfig config = await _repo.loadConfig();
    if (!mounted) return;
    setState(() {
      _language = config.language;
      _threads = config.numThreads;
      _vadThreshold = config.vad.threshold;
      _lowVolumePreset = config.inputGainDb > 0.0;
    });
  }

  Future<void> _saveSetting() async {
    final AsrConfig current = await _repo.loadConfig();
    final AsrConfig updated = current.copyWith(
      language: _language,
      numThreads: _threads,
      inputGainDb: _lowVolumePreset ? 6.0 : 0.0,
      vad: current.vad.copyWith(threshold: _vadThreshold),
    );
    await _repo.saveConfig(updated);
    await widget.controller.applyConfig(updated);
  }

  Future<void> _handleDownloadModel() async {
    setState(() {
      _isDownloading = true;
    });

    try {
      await widget.controller.downloadModel();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('语音模型就绪，可直接离线使用')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('模型下载失败：$e')),
      );
    } finally {
      if (mounted) {
        setState(() {
          _isDownloading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      color: const Color(0xFF141210),
      child: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
        children: <Widget>[
          const Text(
            '语音识别',
            style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w700,
              color: Color(0xFFEDEDED),
              letterSpacing: -0.4,
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            '基于 sherpa-onnx + SenseVoice-Small，纯本地 CPU 推理，支持中/英/粤/日/韩多语种自动检测与标点生成。',
            style: TextStyle(fontSize: 12.5, color: Color(0xFF8A827A)),
          ),
          const SizedBox(height: 24),

          // 分组 1: 当前模型与下载
          _buildGroupHeader('模型管理'),
          _buildSettingsCard(
            children: <Widget>[
              Row(
                children: <Widget>[
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: const Color(0xFF26211E),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: const Color(0xFF38312B), width: 0.8),
                    ),
                    child: const Icon(Icons.psychology_outlined, size: 20, color: Color(0xFFD97706)),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        const Text(
                          'SenseVoice-Small (int8 ONNX)',
                          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Color(0xFFEDEDED)),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          widget.controller.modelReady ? '状态：已就绪 · 本地离线约 240 MB' : '状态：未就绪（需下载模型）',
                          style: TextStyle(
                            fontSize: 11,
                            color: widget.controller.modelReady ? const Color(0xFF10B981) : const Color(0xFFEF4444),
                          ),
                        ),
                      ],
                    ),
                  ),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      side: const BorderSide(color: Color(0xFF38312B)),
                      visualDensity: VisualDensity.compact,
                    ),
                    icon: _isDownloading
                        ? const SizedBox(
                            width: 12,
                            height: 12,
                            child: CircularProgressIndicator(strokeWidth: 1.5, color: Color(0xFFD97706)),
                          )
                        : const Icon(Icons.download_rounded, size: 14, color: Color(0xFFD97706)),
                    label: Text(_isDownloading ? '正在下载…' : (widget.controller.modelReady ? '重新下载' : '下载模型')),
                    onPressed: _isDownloading ? null : _handleDownloadModel,
                  ),
                ],
              ),
              const Divider(color: Color(0xFF26211E), height: 20),
              Row(
                children: <Widget>[
                  const Text('下载镜像源', style: TextStyle(fontSize: 13, color: Color(0xFFEDEDED))),
                  const Spacer(),
                  DropdownButton<String>(
                    value: _selectedSource,
                    dropdownColor: const Color(0xFF211D1A),
                    underline: const SizedBox.shrink(),
                    style: const TextStyle(fontSize: 12, color: Color(0xFFD4CDC5)),
                    items: const <String>[
                      'GitHub 官方源',
                      '国内镜像 (ghfast.top)',
                      '备用镜像 (gh-proxy.com)',
                    ].map((s) => DropdownMenuItem<String>(value: s, child: Text(s))).toList(),
                    onChanged: (String? val) {
                      if (val != null) setState(() => _selectedSource = val);
                    },
                  ),
                ],
              ),
            ],
          ),
          // 分组 2: 识别参数
          _buildGroupHeader('识别与分句参数'),
          _buildSettingsCard(
            children: <Widget>[
              Row(
                children: <Widget>[
                  const Text('默认语音语言', style: TextStyle(fontSize: 13, color: Color(0xFFEDEDED))),
                  const Spacer(),
                  DropdownButton<String>(
                    value: _language,
                    dropdownColor: const Color(0xFF211D1A),
                    underline: const SizedBox.shrink(),
                    style: const TextStyle(fontSize: 12, color: Color(0xFFD4CDC5)),
                    items: const <Map<String, String>>[
                      <String, String>{'code': 'auto', 'label': '自动识别'},
                      <String, String>{'code': 'zh', 'label': '中文（普通话）'},
                      <String, String>{'code': 'yue', 'label': '粤语（广东话）'},
                      <String, String>{'code': 'en', 'label': '英语'},
                      <String, String>{'code': 'ja', 'label': '日语'},
                      <String, String>{'code': 'ko', 'label': '韩语'},
                    ].map((m) => DropdownMenuItem<String>(value: m['code']!, child: Text(m['label']!))).toList(),
                    onChanged: (String? val) {
                      if (val != null) {
                        setState(() => _language = val);
                        _saveSetting();
                      }
                    },
                  ),
                ],
              ),
              const Divider(color: Color(0xFF26211E), height: 20),
              Row(
                children: <Widget>[
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      const Text('推理线程数', style: TextStyle(fontSize: 13, color: Color(0xFFEDEDED))),
                      Text('推荐 2~4 线程以平衡 CPU 占用', style: const TextStyle(fontSize: 11, color: Color(0xFF7A7269))),
                    ],
                  ),
                  const Spacer(),
                  Text('$_threads 线程', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFFD97706))),
                ],
              ),
              Slider(
                value: _threads.toDouble(),
                min: 1,
                max: 8,
                divisions: 7,
                activeColor: const Color(0xFFD97706),
                onChanged: (double v) {
                  setState(() => _threads = v.toInt());
                  _saveSetting();
                },
              ),
              const Divider(color: Color(0xFF26211E), height: 20),
              Material(
                color: Colors.transparent,
                child: SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('微弱声音优化预设 (+6 dB)', style: TextStyle(fontSize: 13, color: Color(0xFFEDEDED))),
                  subtitle: const Text('为原声音频施加增益并降低 VAD 分句阈值，专攻微弱对话', style: TextStyle(fontSize: 11, color: Color(0xFF7A7269))),
                  value: _lowVolumePreset,
                  activeTrackColor: const Color(0xFFD97706),
                  onChanged: (bool val) {
                    setState(() => _lowVolumePreset = val);
                    _saveSetting();
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          _buildGroupHeader('可选模型矩阵 (Whisper Large-v3 Turbo & SenseVoice)'),
          AsrModelPicker(
            controller: widget.controller,
            onChanged: () {
              _loadSettings();
              setState(() {});
            },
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
        style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Color(0xFF8A827A), letterSpacing: 0.3),
      ),
    );
  }

  Widget _buildSettingsCard({required List<Widget> children}) {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF1C1917),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFF26211E), width: 0.8),
      ),
      padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
    );
  }
}
