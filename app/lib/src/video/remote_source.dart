/// 「只存声音」相关的基础判断与来源记录。
///
/// Vimpo 的省空间做法是：下载时只留音轨，画面按需联网补。要做到这一点，
/// 得记住「这条媒体是从哪个网页来的」，以及「上次解析出的直链是哪条、
/// 什么时候会过期」。本文件只放这些与进程、界面都无关的纯数据与纯函数，
/// 解析动作放在 `remote_refill.dart`，避免这里牵进 yt-dlp。
library;

/// 只有音轨、没有画面的容器。命中这些扩展名时不画视频，改画波形。
const Set<String> kAudioOnlyExtensions = <String>{
  'm4a',
  'mp3',
  'aac',
  'opus',
  'oga',
  'ogg',
  'flac',
  'wav',
  'wave',
  'aiff',
  'caf',
  'wma',
  'mka',
  'amr',
};

/// [path] 是否是一个「只有声音」的媒体文件。
///
/// 网络地址一律返回 false：直链后面挂的扩展名不可靠，`.m4a` 也可能是
/// 一个 m3u8 播放列表，猜错就会把好好的画面藏起来。
bool isAudioOnlyFile(String? path) {
  final String value = (path ?? '').trim();
  if (value.isEmpty) return false;
  final int schemeEnd = value.indexOf('://');
  if (schemeEnd > 0) return false;
  final int slash = value.lastIndexOf('/');
  final int backslash = value.lastIndexOf(r'\');
  final String name = value.substring(
    slash > backslash ? slash + 1 : backslash + 1,
  );
  final int dot = name.lastIndexOf('.');
  if (dot < 0 || dot == name.length - 1) return false;
  return kAudioOnlyExtensions.contains(
    name.substring(dot + 1).toLowerCase(),
  );
}

/// 没有明确过期时间时的保守估计：CDN 直链通常能活几小时，不会更长。
const Duration kDirectUrlTtl = Duration(hours: 6);

/// 直链查询串里可能表示过期时间的字段名（大小写不敏感）。
///
/// 各家 CDN 各写各的：CloudFront / S3 用 `Expires`（Unix 秒），
/// bilibili、腾讯云等用 `deadline` / `expire`，还有 `valid_until` 这种写法。
const Set<String> kExpiryQueryKeys = <String>{
  'expires',
  'expire',
  'expire_at',
  'expireat',
  'expiration',
  'deadline',
  'valid_until',
  'validuntil',
  'e',
};

/// 从直链里读出过期时间；读不出来返回 null。
///
/// 值是 Unix 秒/毫秒或 ISO 8601 都能认。数值小于 1e11 时按秒算——
/// 1e11 秒是公元 5138 年，而 1e11 毫秒只是 1973 年，两边不会撞车。
DateTime? directUrlExpiryFromUri(String? url) {
  final String value = (url ?? '').trim();
  if (value.isEmpty) return null;
  final Uri? uri = Uri.tryParse(value);
  if (uri == null) return null;

  DateTime? fromQuery(Map<String, String> query) {
    for (final MapEntry<String, String> entry in query.entries) {
      if (!kExpiryQueryKeys.contains(entry.key.toLowerCase())) continue;
      final DateTime? parsed = _parseExpiryValue(entry.value);
      if (parsed != null) return parsed;
    }
    return null;
  }

  return fromQuery(uri.queryParameters) ??
      // 少数站点把签名参数整个转义进下一层查询串，再试一次不亏。
      _expiryFromNestedQuery(uri.query);
}

DateTime? _expiryFromNestedQuery(String rawQuery) {
  if (rawQuery.isEmpty) return null;
  final String decoded = Uri.decodeComponent(rawQuery);
  final int question = decoded.indexOf('?');
  if (question < 0) return null;
  return directUrlExpiryFromUri(decoded.substring(question + 1));
}

DateTime? _parseExpiryValue(String raw) {
  final String value = raw.trim();
  if (value.isEmpty) return null;
  final int? numeric = int.tryParse(value);
  if (numeric != null) {
    if (numeric <= 0) return null;
    final bool looksLikeMillis = numeric > 100000000000;
    final DateTime parsed = DateTime.fromMillisecondsSinceEpoch(
      looksLikeMillis ? numeric : numeric * 1000,
      isUtc: true,
    );
    // 早于 2001 年的一定是把别的字段认成了过期时间，宁可当作没读到。
    if (parsed.year < 2001) return null;
    return parsed;
  }
  return DateTime.tryParse(value)?.toUtc();
}

const Object _unset = Object();

/// 一处远端来源：从哪个页面下载的，上次解析出的直链是哪条。
///
/// 存进资料库的 `item.json`，因此 [toJson] 必须自描述、坏数据要能退回默认——
/// 读别人的资料库时不能因为一条直链字段就整条打不开。
class RemoteSourceRef {
  const RemoteSourceRef({
    required this.pageUrl,
    this.directUrl,
    this.hasPicture = true,
    this.resolvedAt,
    this.expiresAt,
  });

  /// 原始网页地址。为空表示没记录来源，只能本地播放。
  final String pageUrl;

  /// 上次解析出的直链。CDN 签名会过期，所以它只是缓存。
  final String? directUrl;

  /// 这条直链里是否带画面。只解析音轨时为 false。
  final bool hasPicture;

  /// 直链的解析时刻，用于推算过期。
  final DateTime? resolvedAt;

  /// 直链自报的过期时刻。
  final DateTime? expiresAt;

  bool get hasPageUrl => pageUrl.trim().isNotEmpty;

  bool get hasDirectUrl => (directUrl ?? '').trim().isNotEmpty;

  /// 有直链、且带画面，才算「能补画面」。
  bool get usableForPicture => hasPicture && hasDirectUrl;

  /// 实际过期时刻：直链自报的优先，其次按解析时刻 + [kDirectUrlTtl] 估。
  DateTime? get effectiveExpiry {
    final DateTime? stated = expiresAt;
    if (stated != null) return stated;
    final DateTime? resolved = resolvedAt;
    return resolved?.add(kDirectUrlTtl);
  }

  bool expiredAt(DateTime now) {
    final DateTime? expiry = effectiveExpiry;
    return expiry != null && !now.isBefore(expiry);
  }

  RemoteSourceRef copyWith({
    String? pageUrl,
    Object? directUrl = _unset,
    bool? hasPicture,
    Object? resolvedAt = _unset,
    Object? expiresAt = _unset,
  }) {
    return RemoteSourceRef(
      pageUrl: pageUrl ?? this.pageUrl,
      directUrl: identical(directUrl, _unset)
          ? this.directUrl
          : directUrl as String?,
      hasPicture: hasPicture ?? this.hasPicture,
      resolvedAt: identical(resolvedAt, _unset)
          ? this.resolvedAt
          : resolvedAt as DateTime?,
      expiresAt: identical(expiresAt, _unset)
          ? this.expiresAt
          : expiresAt as DateTime?,
    );
  }

  /// 只留下「来源」本身，直链全部丢掉。直链过期或被拒时用。
  RemoteSourceRef withoutDirectUrl() => RemoteSourceRef(
    pageUrl: pageUrl,
    hasPicture: hasPicture,
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'pageUrl': pageUrl,
    if (hasDirectUrl) 'directUrl': directUrl,
    if (!hasPicture) 'hasPicture': false,
    if (resolvedAt != null) 'resolvedAt': resolvedAt!.toUtc().toIso8601String(),
    if (expiresAt != null) 'expiresAt': expiresAt!.toUtc().toIso8601String(),
  };

  /// 坏数据一律返回 null，由调用方当作「没有来源」处理。
  static RemoteSourceRef? tryParse(Object? value) {
    if (value is! Map) return null;
    final Object? pageUrl = value['pageUrl'];
    if (pageUrl is! String || pageUrl.trim().isEmpty) return null;
    final Object? directUrl = value['directUrl'];
    return RemoteSourceRef(
      pageUrl: pageUrl.trim(),
      directUrl: directUrl is String && directUrl.trim().isNotEmpty
          ? directUrl.trim()
          : null,
      hasPicture: value['hasPicture'] != false,
      resolvedAt: value['resolvedAt'] is String
          ? DateTime.tryParse(value['resolvedAt'] as String)
          : null,
      expiresAt: value['expiresAt'] is String
          ? DateTime.tryParse(value['expiresAt'] as String)
          : null,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is RemoteSourceRef &&
      other.pageUrl == pageUrl &&
      other.directUrl == directUrl &&
      other.hasPicture == hasPicture &&
      other.resolvedAt == resolvedAt &&
      other.expiresAt == expiresAt;

  @override
  int get hashCode => Object.hash(
    pageUrl,
    directUrl,
    hasPicture,
    resolvedAt,
    expiresAt,
  );

  @override
  String toString() =>
      'RemoteSourceRef(pageUrl: $pageUrl, directUrl: $directUrl, '
      'hasPicture: $hasPicture, expiresAt: $expiresAt)';
}
