/// 检查更新。
///
/// Vimpo 用 Sparkle（appcast + EdDSA 签名 + 自动替换 .app），那是 macOS 专属且要求
/// 有签名与发布流水线。这里是跨平台等价物：读一份可配置的版本清单，
/// 比较版本号，有新版就提示并给下载入口——具体怎么装交回给用户。
library;

import 'dart:convert';

import 'package:http/http.dart' as http;

/// 默认更新清单：本仓库的 GitHub Releases。
///
/// GitHub 的 `releases/latest` 同时给 `tag_name` 与 `html_url`，
/// 正好是 [parseReleaseManifest] 认的第二种形状；设置里没填清单地址时用它。
const String kDefaultUpdateManifestUrl =
    'https://api.github.com/repos/2653533859/VoiceSmallASR/releases/latest';

/// 语义化版本（只取 `主.次.修订` 与可选的 `+构建号`）。
class AppVersion implements Comparable<AppVersion> {
  const AppVersion(
    this.major,
    this.minor,
    this.patch, {
    this.build = 0,
  });

  final int major;
  final int minor;
  final int patch;
  final int build;

  /// 解析 `1.7.5`、`v1.7.5`、`1.7.5+12`、`1.7.5-beta.1`。解析不出返回 null。
  static AppVersion? tryParse(String raw) {
    final String trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final String withoutPrefix = trimmed.startsWith('v') || trimmed.startsWith('V')
        ? trimmed.substring(1)
        : trimmed;
    // 预发布后缀不参与比较，直接砍掉
    final String core = withoutPrefix.split('-').first.split('+').first;
    final List<String> parts = core.split('.');
    if (parts.isEmpty || parts.length > 4) return null;
    final List<int> numbers = <int>[];
    for (final String part in parts) {
      final int? value = int.tryParse(part.trim());
      if (value == null || value < 0) return null;
      numbers.add(value);
    }
    while (numbers.length < 3) {
      numbers.add(0);
    }
    int build = 0;
    if (withoutPrefix.contains('+')) {
      final String suffix = withoutPrefix.split('+').last;
      build = int.tryParse(suffix.split('.').first) ?? 0;
    }
    return AppVersion(numbers[0], numbers[1], numbers[2], build: build);
  }

  String get label =>
      build > 0 ? '$major.$minor.$patch+$build' : '$major.$minor.$patch';

  @override
  int compareTo(AppVersion other) {
    if (major != other.major) return major.compareTo(other.major);
    if (minor != other.minor) return minor.compareTo(other.minor);
    if (patch != other.patch) return patch.compareTo(other.patch);
    return build.compareTo(other.build);
  }

  bool operator >(AppVersion other) => compareTo(other) > 0;

  @override
  String toString() => label;
}

/// 一份可下载的新版本。
class AppRelease {
  const AppRelease({
    required this.version,
    required this.downloadUrl,
    this.notes,
  });

  final AppVersion version;
  final String downloadUrl;
  final String? notes;
}

/// 检查结果。
sealed class UpdateCheckResult {
  const UpdateCheckResult();
}

class UpdateUpToDate extends UpdateCheckResult {
  const UpdateUpToDate(this.current);

  final AppVersion current;
}

class UpdateAvailable extends UpdateCheckResult {
  const UpdateAvailable({required this.current, required this.release});

  final AppVersion current;
  final AppRelease release;
}

class UpdateCheckFailed extends UpdateCheckResult {
  const UpdateCheckFailed(this.message);

  final String message;
}

/// 解析版本清单。
///
/// 同时认两种形状：本项目自己的 `{version,url,notes}`，
/// 以及 GitHub Releases 的 `{tag_name,html_url,body}`（省得人人都自己搭清单）。
AppRelease? parseReleaseManifest(Object? decoded) {
  if (decoded is! Map) return null;
  final Object? rawVersion = decoded['version'] ?? decoded['tag_name'];
  // GitHub Releases 的安装包直链在 assets[].browser_download_url 里，
  // 顶层 url 是 API 端点：直接下载只会拿到一段 JSON。
  final Object? rawUrl = _assetDownloadUrl(decoded) ??
      decoded['url'] ??
      decoded['html_url'] ??
      decoded['downloadUrl'];
  if (rawVersion is! String || rawUrl is! String) return null;
  final AppVersion? version = AppVersion.tryParse(rawVersion);
  if (version == null) return null;
  final String url = rawUrl.trim();
  if (url.isEmpty) return null;
  final Object? rawNotes = decoded['notes'] ?? decoded['body'];
  return AppRelease(
    version: version,
    downloadUrl: url,
    notes: rawNotes is String && rawNotes.trim().isNotEmpty
        ? rawNotes.trim()
        : null,
  );
}

/// 取 GitHub Releases 里第一个资产的下载直链，取不到返回 null。
String? _assetDownloadUrl(Map<dynamic, dynamic> decoded) {
  final Object? assets = decoded['assets'];
  if (assets is! List) return null;
  for (final Object? asset in assets) {
    if (asset is! Map) continue;
    final Object? url = asset['browser_download_url'];
    if (url is String && url.trim().isNotEmpty) return url.trim();
  }
  return null;
}

/// 版本检查器。
class UpdateChecker {
  UpdateChecker({
    required this.manifestUrl,
    required this.currentVersion,
    http.Client? client,
    this.timeout = const Duration(seconds: 10),
  }) : _client = client,
       _ownsClient = client == null;

  final String manifestUrl;
  final AppVersion currentVersion;
  final Duration timeout;
  final http.Client? _client;
  final bool _ownsClient;

  Future<UpdateCheckResult> check() async {
    final String url = manifestUrl.trim();
    if (url.isEmpty) {
      return const UpdateCheckFailed('还没有配置更新清单地址');
    }
    final Uri? uri = Uri.tryParse(url);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return const UpdateCheckFailed('更新清单地址不是有效的 http/https 链接');
    }
    final http.Client client = _client ?? http.Client();
    try {
      final http.Response response = await client
          .get(uri, headers: const <String, String>{'Accept': 'application/json'})
          .timeout(timeout);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        return UpdateCheckFailed('检查更新失败（HTTP ${response.statusCode}）');
      }
      final Object? decoded = _decode(response.body);
      if (decoded == null) {
        return const UpdateCheckFailed('更新清单不是有效的 JSON');
      }
      final AppRelease? release = parseReleaseManifest(decoded);
      if (release == null) {
        return const UpdateCheckFailed('更新清单缺少 version 或下载地址');
      }
      if (release.version > currentVersion) {
        return UpdateAvailable(current: currentVersion, release: release);
      }
      return UpdateUpToDate(currentVersion);
    } on Object catch (error) {
      return UpdateCheckFailed('检查更新失败：$error');
    } finally {
      if (_ownsClient) client.close();
    }
  }

  Object? _decode(String body) {
    try {
      return jsonDecode(body);
    } on FormatException {
      return null;
    }
  }
}
