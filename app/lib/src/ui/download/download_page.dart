/// 在线下载页：粘贴链接、选择画质与登录方式、查看进度。
///
/// 下载完成后会把媒体引用登记进资料库，字幕按 `video.<lang>.srt` 收进条目目录。
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import 'package:vsasr_app/src/download/browser_cookies.dart';
import 'package:vsasr_app/src/download/download_controller.dart';
import 'package:vsasr_app/src/download/download_models.dart';
import 'package:vsasr_app/src/settings/app_settings.dart';
import 'package:vsasr_app/src/settings/ui_language.dart';
import 'package:vsasr_app/src/settings/ui_language_pages.dart';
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
        const Divider(height: 1, color: StudioColors.border),
        _buildComposer(strings),
        const Divider(height: 1, color: StudioColors.border),
        Expanded(child: _buildTaskList(strings)),
      ],
    );
  }

  Widget _buildToolBar(AppStrings strings) {
    final ToolResolution? tool = _controller.ytDlp;
    final bool ready = _controller.toolsReady;
    final bool busy = _controller.checkingTools || _controller.deploying;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      color: StudioColors.surface,
      child: Row(
        children: <Widget>[
          Icon(
            ready ? Icons.check_circle_outline : Icons.warning_amber_outlined,
            size: 18,
            color: ready ? StudioColors.success : StudioColors.warning,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  ready
                      ? strings.downloadYtDlpReady
                      : strings.downloadYtDlpUnavailable,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                Text(
                  ready
                      ? '${tool?.source ?? ''}${tool?.version == null ? '' : ' · ${tool!.version}'}'
                      : (_controller.toolsMessage ?? strings.downloadChecking),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11,
                    color: StudioColors.textMuted,
                  ),
                ),
              ],
            ),
          ),
          if (busy)
            const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          else if (!ready)
            OutlinedButton.icon(
              onPressed: () => _controller.deployTools(),
              icon: const Icon(Icons.download_outlined, size: 16),
              label: Text(strings.downloadDeployYtDlp),
            )
          else
            IconButton(
              tooltip: strings.downloadRecheck,
              icon: const Icon(Icons.refresh_outlined, size: 18),
              onPressed: () => _controller.checkTools(),
            ),
        ],
      ),
    );
  }

  Widget _buildComposer(AppStrings strings) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      color: StudioColors.surface,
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
                    prefixIcon: const Icon(Icons.link, size: 18),
                  ),
                  onSubmitted: (_) => _enqueue(),
                ),
              ),
              const SizedBox(width: 10),
              FilledButton.icon(
                onPressed: _enqueue,
                icon: const Icon(Icons.add, size: 18),
                label: Text(strings.downloadEnqueue),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 10,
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
    return SegmentedButton<DownloadFormat>(
      segments: <ButtonSegment<DownloadFormat>>[
        for (final DownloadFormat format in DownloadFormat.values)
          ButtonSegment<DownloadFormat>(
            value: format,
            label: Text(format.labelIn(strings)),
          ),
      ],
      selected: <DownloadFormat>{_options.format},
      onSelectionChanged: (Set<DownloadFormat> next) {
        setState(() => _options = _options.copyWith(format: next.first));
      },
      style: const ButtonStyle(visualDensity: VisualDensity.compact),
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
            DropdownButton<CookiesSource>(
              key: const Key('downloadCookiesSource'),
              value: _options.cookiesSource,
              isDense: true,
              style: const TextStyle(fontSize: 12),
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
              DropdownButton<BrowserKind>(
                key: const Key('downloadCookiesBrowser'),
                value: selected,
                isDense: true,
                style: const TextStyle(fontSize: 12),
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
            style: const TextStyle(fontSize: 11, color: StudioColors.textMuted),
          ),
          if (Platform.isMacOS &&
              statuses[selected]?.access ==
                  BrowserAccess.needsPermission) ...<Widget>[
            const SizedBox(height: 4),
            TextButton.icon(
              key: const Key('downloadOpenFullDiskAccess'),
              onPressed: () => unawaited(openFullDiskAccessSettings()),
              icon: const Icon(Icons.settings_outlined, size: 14),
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
            style: const TextStyle(fontSize: 11, color: StudioColors.textMuted),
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
              const Icon(
                Icons.download_for_offline_outlined,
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
                style: const TextStyle(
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
      padding: const EdgeInsets.all(16),
      itemCount: tasks.length,
      separatorBuilder: (BuildContext _, int _) => const SizedBox(height: 10),
      itemBuilder: (BuildContext context, int index) =>
          _buildTaskCard(tasks[index], strings),
    );
  }

  Widget _buildTaskCard(DownloadTask task, AppStrings strings) {
    final bool active =
        !task.status.isFinished && task.status != DownloadTaskStatus.queued;
    return Card(
      color: StudioColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: const BorderSide(color: StudioColors.border),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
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
                    icon: const Icon(Icons.close, size: 16),
                    onPressed: () => _controller.cancel(task.id),
                  )
                else
                  IconButton(
                    tooltip: strings.downloadRemove,
                    icon: const Icon(Icons.delete_outline, size: 16),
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
                style: const TextStyle(fontSize: 12, color: StudioColors.error),
              ),
            ],
            if (task.note != null) ...<Widget>[
              const SizedBox(height: 4),
              Text(
                task.note!,
                style: const TextStyle(
                  fontSize: 11,
                  color: StudioColors.textMuted,
                ),
              ),
            ],
            const SizedBox(height: 6),
            Row(
              children: <Widget>[
                Text(
                  _detailOf(task, strings),
                  style: const TextStyle(
                    fontSize: 11,
                    color: StudioColors.textMuted,
                  ),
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
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        status.labelIn(strings),
        style: TextStyle(fontSize: 11, color: color),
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
