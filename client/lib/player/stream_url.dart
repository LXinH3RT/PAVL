/// 播放连接（网络流地址与本地文件路径）的校验、标题提取与日志脱敏。
///
/// 地址直接交给 libmpv / FFmpeg 打开，不经过 PAVL 服务端：服务端只负责
/// 局域网片库，网络流与本地文件由客户端本地解码。可以播放的内容取决于
/// 播放内核：HTTP(S) 下的 HLS（m3u8）、DASH、FLV、MP4、MKV、WebM、音频流
/// 等，以及 RTMP(S)、RTSP(S) 直播流；本地支持绝对文件路径、文件夹路径
/// 与 file:// URI。
library;

import 'dart:io';

/// 对话框接受的流媒体协议。
const Set<String> streamUrlSchemes = {
  'http',
  'https',
  'rtmp',
  'rtmps',
  'rtsp',
  'rtsps',
};

/// libmpv 的协议白名单。
///
/// 只放开播放所需的协议，避免远程清单把播放器引向 `concat:`、`lavfi:` 等
/// 本地协议。`udp` / `rtp` 不在对话框接受的地址类型里，保留它们是为了
/// RTSP 在 UDP 传输模式下能正常工作；`tcp` / `tls` / `crypto` / `data`
/// 供 HLS、DASH 的切片与密钥请求使用。
const List<String> playbackProtocolWhitelist = [
  'file',
  'http',
  'https',
  'tcp',
  'tls',
  'crypto',
  'data',
  'rtmp',
  'rtmps',
  'rtsp',
  'rtsps',
  'udp',
  'rtp',
];

/// 本地视频扩展名（小写、不带点）。
///
/// 本地文件夹播放列表只收这些类型，按文件名排序后顺序播放；单个本地文件
/// 不限制扩展名，交给播放内核尝试解码。
const Set<String> localVideoExtensions = {
  'mp4',
  'm4v',
  'mkv',
  'avi',
  'mov',
  'wmv',
  'flv',
  'webm',
  'ts',
  'm2ts',
  'mts',
  'mpg',
  'mpeg',
  'rmvb',
  'rm',
  '3gp',
  'ogv',
  'vob',
  'asf',
  'f4v',
  'divx',
};

/// 校验结果：成功时 [uri] 非空，失败时 [error] 是给用户看的提示。
class StreamUrlResult {
  const StreamUrlResult._({this.uri, this.localPath, this.error});

  const StreamUrlResult.ok(Uri uri) : this._(uri: uri);
  const StreamUrlResult.okLocal(String path, Uri uri)
      : this._(uri: uri, localPath: path);
  const StreamUrlResult.fail(String message) : this._(error: message);

  /// 网络地址的 URI，或本地路径对应的 file:// URI。
  final Uri? uri;

  /// 本地文件/文件夹路径（规范化后）；网络地址为 null。
  final String? localPath;

  final String? error;

  bool get isValid => uri != null;

  /// 是否为本地文件/文件夹路径。
  bool get isLocal => localPath != null;

  /// 存进配置、用于去重与标题的规范值：网络地址是规范化 URI 字符串，
  /// 本地路径是路径本身（显示在首页与播放源列表里更直观）。
  String get value => localPath ?? uri!.toString();
}

bool _looksLikeWindowsPath(String input) =>
    RegExp(r'^[a-zA-Z]:[\\/]').hasMatch(input) || input.startsWith(r'\\');

bool _looksLikePosixPath(String input) =>
    input.startsWith('/') && !input.startsWith('//');

Uri _localFileUri(String path) =>
    Uri.file(path, windows: _looksLikeWindowsPath(path));

/// 校验并规范化用户输入的播放地址：网络流地址或本地文件/文件夹路径。
///
/// 网络地址只接受 [streamUrlSchemes] 中的协议，且必须带主机名；不允许空白
/// 字符。地址必须写全协议，不做「自动补 https://」——局域网里的 http 流很
/// 常见，猜错协议会让本来能放的地址直接连不上。
///
/// 本地路径支持：Windows 盘符绝对路径（`D:\videos\a.mp4`）、UNC、POSIX
/// 绝对路径（`/home/me/a.mp4`）、`~/...` 与 `file://` URI；允许空格
/// （路径里常有空格），也接受资源管理器「复制文件地址」带的一对引号。
/// 是否存在、是否是文件夹由调用方用 [FileSystemEntity] 再检查。
StreamUrlResult parseStreamUrl(String raw) {
  var input = raw.trim();
  if (input.length >= 2 && input.startsWith('"') && input.endsWith('"')) {
    input = input.substring(1, input.length - 1).trim();
  }
  if (input.isEmpty) {
    return const StreamUrlResult.fail('请输入播放地址');
  }
  if (input.contains('\n') || input.contains('\r') || input.contains('\u0000')) {
    return const StreamUrlResult.fail('地址里不能有换行或不可见字符');
  }
  // file:// URI → 本地路径。
  if (input.toLowerCase().startsWith('file://')) {
    final uri = Uri.tryParse(input);
    if (uri == null) {
      return const StreamUrlResult.fail('本地路径格式不正确');
    }
    final String path;
    try {
      path = uri.toFilePath(
        windows: RegExp(r'^/[a-zA-Z]:').hasMatch(uri.path),
      );
    } catch (_) {
      return const StreamUrlResult.fail('本地路径格式不正确');
    }
    if (path.trim().isEmpty || path == '/') {
      return const StreamUrlResult.fail('本地路径不能为空');
    }
    return StreamUrlResult.okLocal(path, _localFileUri(path));
  }
  if (_looksLikeWindowsPath(input)) {
    return StreamUrlResult.okLocal(input, _localFileUri(input));
  }
  if (_looksLikePosixPath(input) || input.startsWith('~/')) {
    final path = input.startsWith('~/')
        ? '${Platform.environment['HOME'] ?? '~'}${input.substring(1)}'
        : input;
    return StreamUrlResult.okLocal(path, _localFileUri(path));
  }
  if (RegExp(r'\s').hasMatch(input)) {
    return const StreamUrlResult.fail('地址里不能有空格或换行');
  }
  final Uri? uri;
  try {
    uri = Uri.parse(input);
  } on FormatException {
    if (!input.contains('://')) {
      return const StreamUrlResult.fail(
        '地址需以 http://、https://、rtmp:// 或 rtsp:// 开头，或填写本机文件/文件夹路径',
      );
    }
    return const StreamUrlResult.fail('地址格式不正确');
  }
  final scheme = uri.scheme.toLowerCase();
  if (scheme.isEmpty) {
    return const StreamUrlResult.fail(
      '地址需以 http://、https://、rtmp:// 或 rtsp:// 开头，或填写本机文件/文件夹路径',
    );
  }
  if (!streamUrlSchemes.contains(scheme)) {
    return StreamUrlResult.fail(
      '不支持 $scheme:// 地址，仅支持 HTTP(S)、RTMP(S)、RTSP(S) 网络流与本机文件路径',
    );
  }
  if (uri.host.isEmpty) {
    return const StreamUrlResult.fail('地址缺少主机名');
  }
  return StreamUrlResult.ok(uri);
}

/// 播放页顶部显示的标题：取地址路径最后一段，没有路径就用主机名。
///
/// 查询参数可能带令牌，不放进标题。
String streamTitleFromUrl(Uri uri) {
  for (final segment in uri.pathSegments.reversed) {
    final value = segment.trim();
    if (value.isNotEmpty) return value;
  }
  return uri.host.isNotEmpty ? uri.host : '网络流';
}

/// 本地路径的最后一段（文件名或文件夹名），去掉末尾分隔符。
String localPathTitle(String path) {
  final trimmed = path.replaceAll(RegExp(r'[\\/]+$'), '');
  final parts = trimmed.split(RegExp(r'[\\/]'));
  for (final part in parts.reversed) {
    if (part.trim().isNotEmpty) return part.trim();
  }
  return path;
}

/// 从「已保存的播放连接值」（网络地址或本地路径）推导标题。
String streamTitleFromValue(String value) {
  final parsed = parseStreamUrl(value);
  if (parsed.isLocal) return localPathTitle(parsed.localPath!);
  if (parsed.isValid) return streamTitleFromUrl(parsed.uri!);
  return '网络流';
}

/// 把输入或已保存的值规范化成去重用的规范值（无效输入原样 trim 返回）。
String canonicalStreamTarget(String input) {
  final parsed = parseStreamUrl(input);
  return parsed.isValid ? parsed.value : input.trim();
}

/// 日志里使用的脱敏地址：去掉用户信息、查询参数与片段。
///
/// 网络流的 query 里常带 token、签名或过期时间，不能原样写进本地日志；
/// 只保留协议、主机、端口与路径，够定位是哪条流即可。
String redactStreamUrl(Uri uri) {
  final buffer = StringBuffer()
    ..write(uri.scheme)
    ..write('://')
    ..write(uri.host);
  if (uri.hasPort) buffer.write(':${uri.port}');
  buffer.write(uri.path.isEmpty ? '/' : uri.path);
  if (uri.query.isNotEmpty) buffer.write('?***');
  if (uri.hasFragment) buffer.write('#***');
  return buffer.toString();
}

final RegExp _streamUrlInText = RegExp(
  r'''(?:https?|rtsps?|rtmps?)://[^\s"'<>]+''',
  caseSensitive: false,
);

/// 把一段文本（通常是 libmpv 的报错或日志）里的网络流地址逐个脱敏。
///
/// mpv 的报错常把带签名的完整 URL 原样带出来，直接写日志或显示到界面上
/// 会把 query 里的令牌泄漏出去；只替换地址部分，其余文字保持原样。
String redactStreamText(String text) {
  return text.replaceAllMapped(_streamUrlInText, (match) {
    final raw = match.group(0)!;
    final uri = Uri.tryParse(raw);
    return uri == null ? raw : redactStreamUrl(uri);
  });
}
