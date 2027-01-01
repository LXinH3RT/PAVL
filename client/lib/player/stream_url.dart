/// 互联网流媒体地址的校验、标题提取与日志脱敏。
///
/// 地址直接交给 libmpv / FFmpeg 打开，不经过 PAVL 服务端：服务端只负责
/// 局域网片库，网络流由客户端本地解码。可以播放的内容取决于播放内核：
/// HTTP(S) 下的 HLS（m3u8）、DASH、FLV、MP4、MKV、WebM、音频流等，以及
/// RTMP(S)、RTSP(S) 直播流。
library;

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

/// 校验结果：成功时 [uri] 非空，失败时 [error] 是给用户看的提示。
class StreamUrlResult {
  const StreamUrlResult._({this.uri, this.error});

  const StreamUrlResult.ok(Uri uri) : this._(uri: uri);
  const StreamUrlResult.fail(String message) : this._(error: message);

  final Uri? uri;
  final String? error;

  bool get isValid => uri != null;
}

/// 校验并规范化用户输入的流媒体地址。
///
/// 只接受 [streamUrlSchemes] 中的协议，且必须带主机名；不允许空白字符。
/// 地址必须写全协议，不做「自动补 https://」——局域网里的 http 流很常见，
/// 猜错协议会让本来能放的地址直接连不上。
StreamUrlResult parseStreamUrl(String raw) {
  final input = raw.trim();
  if (input.isEmpty) {
    return const StreamUrlResult.fail('请输入流媒体地址');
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
        '地址需以 http://、https://、rtmp:// 或 rtsp:// 开头',
      );
    }
    return const StreamUrlResult.fail('地址格式不正确');
  }
  final scheme = uri.scheme.toLowerCase();
  if (scheme.isEmpty) {
    return const StreamUrlResult.fail(
      '地址需以 http://、https://、rtmp:// 或 rtsp:// 开头',
    );
  }
  if (!streamUrlSchemes.contains(scheme)) {
    return StreamUrlResult.fail(
      '不支持 $scheme:// 地址，仅支持 HTTP(S)、RTMP(S)、RTSP(S) 网络流',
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
