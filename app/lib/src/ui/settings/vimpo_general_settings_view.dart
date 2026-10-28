/// Vimpo 1:1 像素级「通用」设置页（对齐 GeneralSettingsPage 规范）。
library;

import 'package:flutter/material.dart';
import 'package:vsasr_app/src/audio/yt_dlp_downloader.dart';
class VimpoGeneralSettingsView extends StatefulWidget {
  const VimpoGeneralSettingsView({
    super.key,
    this.currentLibraryPath = '/Volumes/EAGET/VV/影视库.vimpo',
    this.currentVersion = '1.7.5 (100)',
    this.onSwitchLibrary,
    this.onCheckUpdate,
    this.onRedetectComponents,
  });

  final String currentLibraryPath;
  final String currentVersion;
  final VoidCallback? onSwitchLibrary;
  final VoidCallback? onCheckUpdate;
  final VoidCallback? onRedetectComponents;

  @override
  State<VimpoGeneralSettingsView> createState() => _VimpoGeneralSettingsViewState();
}

class _VimpoGeneralSettingsViewState extends State<VimpoGeneralSettingsView> {
  String _selectedLanguage = '跟随系统';
  bool _autoCheckUpdate = true;
  bool _fullscreenOnOpen = false;
  String _selectedBrowser = '不使用';
  String _ytDlpStatus = '已纳管 · 运行正常';
  final String _ffmpegStatus = '9.0.2 · 由 Vimpo 管理';
  bool _isChecking = false;

  Future<void> _detectComponents() async {
    widget.onRedetectComponents?.call();
    if (widget.onRedetectComponents != null) return;

    setState(() => _isChecking = true);
    try {
      final bool available = await const YtDlpDownloader().isAvailable();
      final String? resolved = await const YtDlpDownloader().resolveExecutable();
      if (!mounted) return;
      setState(() {
        _isChecking = false;
        if (available) {
          _ytDlpStatus = '已就绪 · ${resolved != null ? resolved.split('/').last : '系统环境'}';
        } else {
          _ytDlpStatus = '未检测到 · 请通过 brew install yt-dlp 安装';
        }
      });
    } catch (_) {
      if (mounted) setState(() => _isChecking = false);
    }
  }
  @override
  Widget build(BuildContext context) {
    return Container(
      color: const Color(0xFF141210),
      child: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
        children: <Widget>[
          // 分组 1: 资料库
          _buildGroupHeader('资料库'),
          _buildSettingsCard(
            children: <Widget>[
              Row(
                children: <Widget>[
                  const Text(
                    '当前资料库',
                    style: TextStyle(fontSize: 13, color: Color(0xFFEDEDED), fontWeight: FontWeight.w500),
                  ),
                  const Spacer(),
                  Text(
                    widget.currentLibraryPath,
                    style: const TextStyle(fontSize: 12, color: Color(0xFF9E968F), fontFamily: 'monospace'),
                  ),
                  const SizedBox(width: 8),
                  const Icon(Icons.folder_outlined, size: 16, color: Color(0xFF9E968F)),
                  const SizedBox(width: 12),
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      side: const BorderSide(color: Color(0xFF38322D)),
                    ),
                    onPressed: widget.onSwitchLibrary,
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text('切换', style: TextStyle(fontSize: 12, color: Color(0xFFEDEDED))),
                        SizedBox(width: 4),
                        Icon(Icons.keyboard_arrow_down_rounded, size: 14, color: Color(0xFFEDEDED)),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              const Text(
                '每部影片是资料库里的一个文件夹，视频、封面、字幕和 item.json 都是普通文件。切换资料库会停止进行中的任务。',
                style: TextStyle(fontSize: 11, color: Color(0xFF7A7269), height: 1.4),
              ),
            ],
          ),

          const SizedBox(height: 24),
          // 分组 2: 语言
          _buildGroupHeader('语言'),
          _buildSettingsCard(
            children: <Widget>[
              Row(
                children: <Widget>[
                  const Text('界面语言', style: TextStyle(fontSize: 13, color: Color(0xFFEDEDED))),
                  const Spacer(),
                  _buildDropdown<String>(
                    value: _selectedLanguage,
                    items: const <String>['跟随系统', '简体中文', '繁體中文', 'English', '日本語'],
                    onChanged: (String val) => setState(() => _selectedLanguage = val),
                  ),
                ],
              ),
            ],
          ),

          const SizedBox(height: 24),
          // 分组 3: 更新
          _buildGroupHeader('更新'),
          _buildSettingsCard(
            children: <Widget>[
              Row(
                children: <Widget>[
                  const Text('自动检查更新', style: TextStyle(fontSize: 13, color: Color(0xFFEDEDED))),
                  const Spacer(),
                  Switch(
                    value: _autoCheckUpdate,
                    activeTrackColor: const Color(0xFFD97706),
                    onChanged: (bool val) => setState(() => _autoCheckUpdate = val),
                  ),
                ],
              ),
              const Divider(color: Color(0xFF26211E), height: 16),
              Row(
                children: <Widget>[
                  Text('当前版本 ${widget.currentVersion}', style: const TextStyle(fontSize: 13, color: Color(0xFFEDEDED))),
                  const Spacer(),
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      side: const BorderSide(color: Color(0xFF38322D)),
                    ),
                    onPressed: widget.onCheckUpdate,
                    child: const Text('检查更新…', style: TextStyle(fontSize: 12, color: Color(0xFFEDEDED))),
                  ),
                ],
              ),
            ],
          ),

          const SizedBox(height: 24),
          // 分组 4: 播放
          _buildGroupHeader('播放'),
          _buildSettingsCard(
            children: <Widget>[
              Row(
                children: <Widget>[
                  const Text('打开影片时全屏', style: TextStyle(fontSize: 13, color: Color(0xFFEDEDED))),
                  const Spacer(),
                  Switch(
                    value: _fullscreenOnOpen,
                    activeTrackColor: const Color(0xFFD97706),
                    onChanged: (bool val) => setState(() => _fullscreenOnOpen = val),
                  ),
                ],
              ),
            ],
          ),

          const SizedBox(height: 24),
          // 分组 5: 组件
          _buildGroupHeader('组件'),
          _buildSettingsCard(
            children: <Widget>[
              // yt-dlp 行
              Row(
                children: <Widget>[
                  Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: const Color(0xFF382A1C),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: const Icon(Icons.arrow_downward_rounded, size: 18, color: Color(0xFFF59E0B)),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        const Text('yt-dlp', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Color(0xFFEDEDED))),
                        Text(_ytDlpStatus, style: const TextStyle(fontSize: 11, color: Color(0xFF9E968F))),
                      ],
                    ),
                  ),
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      side: const BorderSide(color: Color(0xFF38322D)),
                    ),
                    onPressed: () {},
                    child: const Text('更多', style: TextStyle(fontSize: 11.5, color: Color(0xFFEDEDED))),
                  ),
                ],
              ),
              const Divider(color: Color(0xFF26211E), height: 16),
              // FFmpeg 行
              Row(
                children: <Widget>[
                  Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: const Color(0xFF1E3A28),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: const Icon(Icons.movie_creation_rounded, size: 18, color: Color(0xFF10B981)),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        const Text('FFmpeg', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Color(0xFFEDEDED))),
                        Text(_ffmpegStatus, style: const TextStyle(fontSize: 11, color: Color(0xFF9E968F))),
                      ],
                    ),
                  ),
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      side: const BorderSide(color: Color(0xFF38322D)),
                    ),
                    onPressed: () {},
                    child: const Text('更多', style: TextStyle(fontSize: 11.5, color: Color(0xFFEDEDED))),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: <Widget>[
                  const Expanded(
                    child: Text(
                      '安装在 Vimpo 自己的文件夹中，不会改动系统。语音识别已内置，只需在「语音识别」中下载模型。',
                      style: TextStyle(fontSize: 11, color: Color(0xFF7A7269), height: 1.4),
                    ),
                  ),
                  TextButton(
                    onPressed: () {
                      _detectComponents();
                      widget.onRedetectComponents?.call();
                    },
                    child: const Text('重新检测', style: TextStyle(fontSize: 12, color: Color(0xFF3B82F6))),
                  ),
                ],
              ),
            ],
          ),

          const SizedBox(height: 24),
          // 分组 6: 网络
          _buildGroupHeader('网络'),
          _buildSettingsCard(
            children: <Widget>[
              Row(
                children: <Widget>[
                  const Text('使用浏览器登录信息', style: TextStyle(fontSize: 13, color: Color(0xFFEDEDED))),
                  const Spacer(),
                  _buildDropdown<String>(
                    value: _selectedBrowser,
                    items: const <String>['不使用', 'Safari', 'Chrome', 'Edge'],
                    onChanged: (String val) => setState(() => _selectedBrowser = val),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 32),
        ],
      ),
    );
  }

  Widget _buildGroupHeader(String title) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(
        title,
        style: const TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w700,
          color: Color(0xFF9E968F),
        ),
      ),
    );
  }

  Widget _buildSettingsCard({required List<Widget> children}) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF1E1A17),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFF2E2824), width: 0.8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
  }

  Widget _buildDropdown<T>({
    required T value,
    required List<T> items,
    required ValueChanged<T> onChanged,
  }) {
    return Container(
      height: 28,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: const Color(0xFF26211E),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: const Color(0xFF38322D)),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          value: value,
          isDense: true,
          dropdownColor: const Color(0xFF211D1A),
          icon: const Icon(Icons.unfold_more_rounded, size: 14, color: Color(0xFF9E968F)),
          style: const TextStyle(fontSize: 12, color: Color(0xFFEDEDED)),
          items: items.map((T item) {
            return DropdownMenuItem<T>(
              value: item,
              child: Text(item.toString()),
            );
          }).toList(),
          onChanged: (T? val) {
            if (val != null) onChanged(val);
          },
        ),
      ),
    );
  }
}
