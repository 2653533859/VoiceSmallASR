/// 媒体来源判定：本地文件路径，还是网络地址。
///
/// 播放器现在两种来源都吃，但很多能力（ffmpeg 抽帧、字幕缓存、离线识别）
/// 只能作用在磁盘文件上。与其在每处各写一遍判断，不如统一在这里判定，
/// 调用方只需问一句 [isNetworkMediaSource]。
library;

/// 认定为网络串流的协议。
const Set<String> kNetworkMediaSchemes = <String>{'http', 'https'};

/// [source] 是否是网络地址而不是本地文件路径。
///
/// 只看协议，不做网络请求：本地路径（含 Windows 盘符）一律算本地。
bool isNetworkMediaSource(String? source) {
  final String value = (source ?? '').trim();
  if (value.isEmpty) return false;
  final Uri? uri = Uri.tryParse(value);
  if (uri == null || !uri.hasScheme) return false;
  return kNetworkMediaSchemes.contains(uri.scheme.toLowerCase());
}

/// 把来源转成 media_kit 能吃的 URI。
///
/// 网络地址原样透传（可能带查询串与锚点，不能被重编码），
/// 本地路径走 [Uri.file] 转义空格与中文。
String mediaSourceToUri(String source) =>
    isNetworkMediaSource(source) ? source.trim() : Uri.file(source).toString();

/// 列表/标题展示用的短名：网络地址取路径末段，本地路径取文件名。
String mediaSourceLabel(String source) {
  final String value = source.trim();
  if (!isNetworkMediaSource(value)) {
    final int separator = value.lastIndexOf('/');
    final int backslash = value.lastIndexOf(r'\');
    final int cut = separator > backslash ? separator : backslash;
    return cut < 0 ? value : value.substring(cut + 1);
  }
  final Uri uri = Uri.parse(value);
  final List<String> segments = uri.pathSegments;
  if (segments.isNotEmpty && segments.last.isNotEmpty) return segments.last;
  return uri.host;
}
