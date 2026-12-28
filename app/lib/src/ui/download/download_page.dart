/// 在线下载页：粘贴链接、选择画质与登录方式、查看进度。
///
/// 下载完成后会把媒体引用登记进资料库，字幕按 `video.<lang>.srt` 收进条目目录。
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'package:vsasr_app/src/download/browser_cookies.dart';
import 'package:vsasr_app/src/download/download_controller.dart';
import 'package:vsasr_app/src/download/download_models.dart';
import 'package:vsasr_app/src/settings/app_settings.dart';
import 'package:vsasr_app/src/settings/ui_language.dart';
import 'package:vsasr_app/src/settings/ui_language_pages.dart';
import 'package:vsasr_app/src/ui/theme/apple_glass.dart';
import 'package:vsasr_app/src/ui/theme/studio_theme.dart';

class DownloadPage extends StatefulWidget {
  const DownloadPage({
    super.key,
    required this.controller,
    this.pickCookiesFile,
    this.onOpenLibraryItem,
    this.settingsRepository,
    this.browserCookieProbe,
  });

  final DownloadController controller;

  /// 选择 Netscape 格式的 cookies 文件。
  final Future<String?> Function()? pickCookiesFile;

  /// 点击「在资料库中显示」时回调资料库条目 ID。
  final ValueChanged<String>? onOpenLibraryItem;

  /// 登录信息来源会持久化；为空时只在当前会话有效。
  final AppSettingsRepository? settingsRepository;

  /// 浏览器登录信息探测。为空时按文件系统探测（测试可注入替身）。
  final BrowserCookieProbe? browserCookieProbe;

  @override
  State<DownloadPage> createState() => _DownloadPageState();
}

class _DownloadPageState extends State<DownloadPage> {
  final TextEditingController _urlController = TextEditingController();
  DownloadOptions _options = const DownloadOptions();

  /// 浏览器登录信息的探测结果；空表示还没探测。
  List<BrowserCookieStatus> _browserStatuses = const <BrowserCookieStatus>[];

  DownloadController get _controller => widget.controller;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _controller.checkTools();
    });
    unawaited(_loadCookieOptions());
  }

  /// 读回上次选的登录信息来源，并探测本机浏览器能不能读。
  Future<void> _loadCookieOptions() async {
    final AppSettingsRepository? repository = widget.settingsRepository;
    if (repository != null) {
      try {
        final DownloadCookieOptions saved = await repository
            .loadDownloadCookieOptions();
        if (!mounted) return;
        setState(() => _options = saved.applyTo(_options));
      } on Object {
        // 读不到就用默认（不登录）。
      }
    }
    await _probeBrowsers();
  }

  Future<void> _probeBrowsers() async {
    final BrowserCookieProbe probe =
        widget.browserCookieProbe ??
        FileSystemBrowserCookieProbe(
          homeDirectory: Directory(
            Platform.environment['HOME'] ??
                Platform.environment['USERPROFILE'] ??
                '.',
          ),
          platform: Platform.operatingSystem,
        );
    final List<BrowserCookieStatus> statuses;
    try {
      statuses = await probe.probe(BrowserKind.values);
    } on Object {
      return;
    }
    if (!mounted) return;
    setState(() => _browserStatuses = statuses);
  }

  void _updateCookies(DownloadOptions options) {
    setState(() => _options = options);
    final AppSettingsRepository? repository = widget.settingsRepository;
    if (repository == null) return;
    unawaited(
      repository.saveDownloadCookieOptions(
        DownloadCookieOptions.fromOptions(options),
      ),
    );
  }

  @override
  void didUpdateWidget(covariant DownloadPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onChanged);
      _controller.addListener(_onChanged);
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_onChanged);
    _urlController.dispose();
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final AppStrings strings = AppStrings.of(context);
    return Column(
      children: <Widget>[
        _buildToolBar(strings),
        _buildComposer(strings),
        Expanded(child: _buildTaskList(strings)),
      ],
    );
  }

  Widget _buildToolBar(AppStrings strings) {
    final ToolResolution? tool = _controller.ytDlp;
    final bool ready = _controller.toolsReady;
    final bool busy = _controller.checkingTools || _controller.deploying;

    return AppleGlassSurface(
      margin: const EdgeInsets.fromLTRB(20, 16, 20, 0),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      borderRadius: BorderRadius.circular(StudioRadius.xl),
      child: Row(
        children: <Widget>[
          if (busy)
            const SizedBox.square(
              dimension: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          else
            Icon(
              ready
                  ? CupertinoIcons.checkmark_circle
                  : CupertinoIcons.exclamationmark_triangle,
              size: 18,
              color: ready ? StudioColors.success : StudioColors.warning,
            ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  busy
                      ? 'yt-dlp · ${_controller.deploying ? strings.downloadDeployYtDlp : strings.downloadChecking}'
                      : ready
                      ? strings.downloadYtDlpReady
                      : strings.downloadYtDlpUnavailable,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                if (!busy ||
                    _controller.deploying && _controller.toolsMessage != null)
                  Text(
                    ready
                        ? '${tool?.source ?? ''}${tool?.version == null ? '' : ' · ${tool!.version}'}'
                        : (_controller.toolsMessage ??
                              strings.downloadChecking),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      color: StudioColors.textSecondary,
                    ),
                  ),
              ],
            ),
          ),
          if (!busy && !ready)
            OutlinedButton.icon(
              onPressed: () => _controller.deployTools(),
              icon: const Icon(CupertinoIcons.arrow_down_circle, size: 16),
              label: Text(strings.downloadDeployYtDlp),
            )
          else if (!busy)
            IconButton(
              tooltip: strings.downloadRecheck,
              icon: const Icon(CupertinoIcons.arrow_clockwise, size: 17),
              onPressed: () => _controller.checkTools(),
            ),
        ],
      ),
    );
  }

  Widget _buildComposer(AppStrings strings) {
    return AppleGlassSurface(
      margin: const EdgeInsets.fromLTRB(20, 12, 20, 4),
      padding: const EdgeInsets.all(14),
      borderRadius: BorderRadius.circular(StudioRadius.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: TextField(
                  key: const Key('downloadUrlField'),
                  controller: _urlController,
                  decoration: InputDecoration(
                    hintText: strings.downloadUrlHint,
                    isDense: true,
                    prefixIcon: const Icon(CupertinoIcons.link, size: 16),
                  ),
                  onSubmitted: (_) => _enqueue(),
                ),
              ),
              const SizedBox(width: 10),
              FilledButton.icon(
                onPressed: _enqueue,
                icon: const Icon(CupertinoIcons.plus, size: 16),
                label: Text(strings.downloadEnqueue),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              _segmentedFormat(strings),
              _buildSubtitleToggle(strings),
              _buildCookiesControl(strings),
            ],
          ),
        ],
      ),
    );
  }

  Widget _segmentedFormat(AppStrings strings) {
    return AppleGlassSurface(
      borderRadius: BorderRadius.circular(StudioRadius.xl),
      blurSigma: 0,
      padding: const EdgeInsets.all(3),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: DownloadFormat.values.map((DownloadFormat format) {
          final bool selected = _options.format == format;
          return AppleInteractiveSurface(
            borderRadius: BorderRadius.circular(StudioRadius.md),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
            selected: selected,
            selectedColor: StudioColors.primary.withValues(alpha: 0.16),
            selectedBorder: Border.all(
              color: StudioColors.primary.withValues(alpha: 0.3),
              width: 0.8,
            ),
            onTap: () =>
                setState(() => _options = _options.copyWith(format: format)),
            child: Text(
              format.labelIn(strings),
              style: TextStyle(
                fontSize: 12,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: selected
                    ? StudioColors.primary
                    : StudioColors.textSecondary,
              ),
            ),
          );
        }).toList(),
      ),
    );
  }

  Widget _buildSubtitleToggle(AppStrings strings) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        SizedBox(
          height: 24,
          width: 24,
          child: Checkbox(
            value: _options.withSubtitles,
            onChanged: (bool? value) {
              setState(
                () =>
                    _options = _options.copyWith(withSubtitles: value ?? false),
              );
            },
          ),
        ),
        const SizedBox(width: 4),
        Text(
          strings.downloadWithSubtitles,
          style: const TextStyle(fontSize: 12),
        ),
      ],
    );
  }

  Widget _buildCookiesControl(AppStrings strings) {
    final Map<BrowserKind, BrowserCookieStatus> statuses =
        <BrowserKind, BrowserCookieStatus>{
          for (final BrowserCookieStatus status in _browserStatuses)
            status.kind: status,
        };
    final BrowserKind? selected = BrowserKind.tryParse(_options.browserName);
    // 探测还没回来时先不显示浏览器下拉——列一堆"未安装"的选项是噪音。
    final bool probing = _browserStatuses.isEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Wrap(
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: <Widget>[
            Text(
              strings.downloadLoginMethod,
              style: const TextStyle(fontSize: 12),
            ),
            AppleDropdown<CookiesSource>(
              dropdownKey: const Key('downloadCookiesSource'),
              value: _options.cookiesSource,
              items: <DropdownMenuItem<CookiesSource>>[
                for (final CookiesSource source in CookiesSource.values)
                  DropdownMenuItem<CookiesSource>(
                    value: source,
                    child: Text(source.labelIn(strings)),
                  ),
              ],
              onChanged: (CookiesSource? value) {
                if (value == null) return;
                _updateCookies(
                  _options.copyWith(
                    cookiesSource: value,
                    clearBrowserName: value != CookiesSource.browser,
                    clearCookiesFile: value != CookiesSource.file,
                    browserName: value == CookiesSource.browser
                        ? _firstUsableBrowser()?.ytDlpName
                        : null,
                  ),
                );
              },
            ),
            if (_options.cookiesSource == CookiesSource.browser &&
                !probing) ...<Widget>[
              AppleDropdown<BrowserKind>(
                dropdownKey: const Key('downloadCookiesBrowser'),
                value: selected,
                items: <DropdownMenuItem<BrowserKind>>[
                  for (final BrowserKind kind in BrowserKind.values)
                    DropdownMenuItem<BrowserKind>(
                      value: kind,
                      // 平台不支持的直接禁掉：选了也读不到。
                      enabled:
                          statuses[kind]?.access != BrowserAccess.unsupported,
                      child: Text(
                        _browserItemLabel(kind, statuses[kind], strings),
                      ),
                    ),
                ],
                onChanged: (BrowserKind? value) {
                  if (value == null) return;
                  _updateCookies(
                    _options.copyWith(browserName: value.ytDlpName),
                  );
                },
              ),
            ],
            if (_options.cookiesSource == CookiesSource.file) ...<Widget>[
              OutlinedButton(
                key: const Key('downloadCookiesFile'),
                onPressed: widget.pickCookiesFile == null ? null : _pickCookies,
                child: Text(
                  _options.cookiesFile == null
                      ? strings.downloadPickCookiesFile
                      : _shortFileName(_options.cookiesFile!),
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            ],
          ],
        ),
        if (_options.cookiesSource == CookiesSource.browser &&
            selected != null) ...<Widget>[
          const SizedBox(height: 4),
          Text(
            statuses[selected]?.hintIn(
                  strings,
                  platform: Platform.operatingSystem,
                ) ??
                strings.downloadDetectingCookies(selected.label),
            key: const Key('downloadCookiesBrowserHint'),
            style: TextStyle(fontSize: 12, color: StudioColors.textSecondary),
          ),
          if (Platform.isMacOS &&
              statuses[selected]?.access ==
                  BrowserAccess.needsPermission) ...<Widget>[
            const SizedBox(height: 4),
            TextButton.icon(
              key: const Key('downloadOpenFullDiskAccess'),
              onPressed: () => unawaited(openFullDiskAccessSettings()),
              icon: const Icon(CupertinoIcons.gear_alt, size: 14),
              label: Text(
                strings.downloadOpenFullDiskAccess,
                style: const TextStyle(fontSize: 11),
              ),
            ),
          ],
        ],
        if (_options.cookiesSource == CookiesSource.browser) ...<Widget>[
          const SizedBox(height: 2),
          Text(
            strings.downloadLoginReminder,
            style: TextStyle(fontSize: 12, color: StudioColors.textSecondary),
          ),
        ],
      ],
    );
  }

  /// 下拉里的浏览器名后面带上状态，没装的直接看出来。
  String _browserItemLabel(
    BrowserKind kind,
    BrowserCookieStatus? status,
    AppStrings strings,
  ) {
    final BrowserAccess? access = status?.access;
    final String suffix = access == null
        ? ''
        : strings.browserStatusSuffix(
            access,
            installed: status?.installed ?? false,
          );
    return '${kind.label}$suffix';
  }

  /// 切到「浏览器」时默认选中第一个能用的；一个都没有就选 Safari（提示会说明）。
  BrowserKind? _firstUsableBrowser() {
    for (final BrowserCookieStatus status in _browserStatuses) {
      if (status.usable) return status.kind;
    }
    for (final BrowserCookieStatus status in _browserStatuses) {
      if (status.access == BrowserAccess.needsPermission) return status.kind;
    }
    return _browserStatuses.isEmpty ? null : _browserStatuses.first.kind;
  }

  Widget _buildTaskList(AppStrings strings) {
    final List<DownloadTask> tasks = _controller.tasks;
    if (tasks.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(
                CupertinoIcons.cloud_download,
                size: 40,
                color: StudioColors.textPlaceholder,
              ),
              const SizedBox(height: 12),
              Text(
                strings.downloadEmptyTitle,
                key: const Key('downloadEmptyTitle'),
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                strings.downloadEmptyBody,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12,
                  color: StudioColors.textSecondary,
                ),
              ),
            ],
          ),
        ),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
      itemCount: tasks.length,
      separatorBuilder: (BuildContext _, int _) => const SizedBox(height: 12),
      itemBuilder: (BuildContext context, int index) =>
          _buildTaskCard(tasks[index], strings),
    );
  }

  Widget _buildTaskCard(DownloadTask task, AppStrings strings) {
    final bool active =
        !task.status.isFinished && task.status != DownloadTaskStatus.queued;
    return AppleGlassSurface(
      borderRadius: BorderRadius.circular(StudioRadius.lg),
      blurSigma: 0,
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  task.title ?? task.url,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              _statusChip(task.status, strings),
              if (!task.status.isFinished)
                IconButton(
                  tooltip: strings.downloadCancel,
                  icon: const Icon(CupertinoIcons.xmark, size: 15),
                  onPressed: () => _controller.cancel(task.id),
                )
              else
                IconButton(
                  tooltip: strings.downloadRemove,
                  icon: const Icon(CupertinoIcons.trash, size: 15),
                  onPressed: () => _controller.remove(task.id),
                ),
            ],
          ),
          const SizedBox(height: 8),
          if (active || task.status == DownloadTaskStatus.done)
            LinearProgressIndicator(
              value: task.status == DownloadTaskStatus.done
                  ? 1
                  : (task.percent <= 0 ? null : task.percent),
              minHeight: 4,
              color: StudioColors.primary,
              backgroundColor: StudioColors.timelineTrack,
            ),
          if (task.error != null) ...<Widget>[
            const SizedBox(height: 8),
            Text(
              task.error!,
              style: TextStyle(fontSize: 12, color: StudioColors.error),
            ),
          ],
          if (task.note != null) ...<Widget>[
            const SizedBox(height: 4),
            Text(
              task.note!,
              style: TextStyle(fontSize: 11, color: StudioColors.textMuted),
            ),
          ],
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Text(
                _detailOf(task, strings),
                style: TextStyle(fontSize: 11, color: StudioColors.textMuted),
              ),
              const Spacer(),
              if (task.status == DownloadTaskStatus.failed)
                TextButton(
                  onPressed: () => _controller.retry(task.id),
                  child: Text(strings.downloadRetry),
                ),
              if (task.status == DownloadTaskStatus.done &&
                  task.libraryItemId != null &&
                  widget.onOpenLibraryItem != null)
                TextButton(
                  onPressed: () =>
                      widget.onOpenLibraryItem!(task.libraryItemId!),
                  child: Text(strings.downloadShowInLibrary),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _statusChip(DownloadTaskStatus status, AppStrings strings) {
    final Color color = switch (status) {
      DownloadTaskStatus.done => StudioColors.success,
      DownloadTaskStatus.failed => StudioColors.error,
      DownloadTaskStatus.cancelled => StudioColors.textMuted,
      _ => StudioColors.primary,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(StudioRadius.xs),
      ),
      child: Text(
        status.labelIn(strings),
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }

  String _detailOf(DownloadTask task, AppStrings strings) {
    final List<String> parts = <String>[task.options.format.labelIn(strings)];
    if (task.phase != null) parts.add(task.phase!);
    if (task.speed != null) parts.add(task.speed!);
    if (task.eta != null) parts.add(strings.downloadEta(task.eta!));
    if (task.status == DownloadTaskStatus.done &&
        task.subtitlePaths.isNotEmpty) {
      parts.add(strings.downloadSubtitleCount(task.subtitlePaths.length));
    }
    return parts.join(' · ');
  }

  Future<void> _enqueue() async {
    final String url = _urlController.text.trim();
    if (url.isEmpty) return;
    _urlController.clear();
    await _controller.enqueue(url, options: _options);
  }

  Future<void> _pickCookies() async {
    final String? path = await widget.pickCookiesFile?.call();
    if (path == null || path.isEmpty || !mounted) return;
    _updateCookies(_options.copyWith(cookiesFile: path));
  }

  static String _shortFileName(String path) {
    final List<String> parts = path.split('/');
    final String last = parts.isEmpty ? path : parts.last;
    return last.length <= 24 ? last : '${last.substring(0, 24)}…';
  }
}
