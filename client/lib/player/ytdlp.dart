/// 网页视频解析：可选的 yt-dlp 集成、Cookie 管理与自动下载。
///
/// yt-dlp 是第三方通用解析工具（Unlicense），只在用户开启后使用：把视频网站
/// 页面地址解析成可直接播放的媒体直链（可能音视频分离）。未开启时网络地址
/// 仍按直链直接交给 libmpv。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import '../store/app_store.dart';
import 'stream_url.dart';

/// 解析失败；[message] 可直接展示给用户。
class StreamResolveException implements Exception {
  const StreamResolveException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// yt-dlp 下载失败。
class YtDlpDownloadException implements Exception {
  const YtDlpDownloadException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 解析后的可直接播放媒体。
class ResolvedMedia {
  const ResolvedMedia({
    required this.url,
    this.audioUrl,
    required this.title,
    this.headers = const <String, String>{},
    this.isLive = false,
    this.notice,
  });

  /// 交给 libmpv 打开的视频地址（或合并流地址）。
  final String url;

  /// 音视频分离时的外挂音频地址；没有分离时为 null。
  final String? audioUrl;

  /// 视频标题。
  final String title;

  /// 请求媒体时带的请求头（由 yt-dlp 返回）。
  final Map<String, String> headers;

  final bool isLive;

  /// 给用户的提示（例如浏览器登录态失败后回退到 cookies.txt 的原因）。
  final String? notice;

  ResolvedMedia withNotice(String? value) => ResolvedMedia(
        url: url,
        audioUrl: audioUrl,
        title: title,
        headers: headers,
        isLive: isLive,
        notice: value,
      );
}

/// 可直接识别的媒体扩展名（小写、不带点）。
const Set<String> _directMediaExtensions = {
  'mp4', 'm4v', 'mkv', 'avi', 'mov', 'wmv', 'flv', 'webm', 'ts', 'm2ts', 'mts',
  'mpg', 'mpeg', 'rmvb', 'rm', '3gp', 'ogv', 'vob', 'asf', 'f4v', 'divx',
  'm3u8', 'mpd', 'mp3', 'm4a', 'aac', 'flac', 'wav', 'ogg', 'opus',
};

/// 是否是不需要网页解析、可直接交给 libmpv 的媒体地址。
bool isDirectMediaUrl(String raw) {
  final parsed = parseStreamUrl(raw);
  if (!parsed.isValid) return false;
  final uri = parsed.uri!;
  final scheme = uri.scheme.toLowerCase();
  if (scheme == 'rtmp' || scheme == 'rtmps' || scheme == 'rtsp' || scheme == 'rtsps') {
    return true;
  }
  if (scheme != 'http' && scheme != 'https') return false;
  final segments = uri.pathSegments;
  if (segments.isEmpty) return false;
  final last = segments.last.toLowerCase();
  final dot = last.lastIndexOf('.');
  if (dot < 0) return false;
  return _directMediaExtensions.contains(last.substring(dot + 1));
}

/// 这个网络地址是否需要交给 yt-dlp 解析（http(s) 且不是明显直链）。
bool shouldResolveWithYtDlp(String raw) {
  final parsed = parseStreamUrl(raw);
  if (!parsed.isValid || parsed.isLocal) return false;
  final scheme = parsed.uri!.scheme.toLowerCase();
  if (scheme != 'http' && scheme != 'https') return false;
  return !isDirectMediaUrl(raw);
}

// ---------------------------------------------------------------------------
// 路径与可执行文件
// ---------------------------------------------------------------------------

/// PAVL 自动下载的 yt-dlp 存放位置。
String managedYtDlpPath() {
  final dir = Directory('${appDataDir().path}${Platform.pathSeparator}bin');
  final name = Platform.isWindows ? 'yt-dlp.exe' : 'yt-dlp';
  return '${dir.path}${Platform.pathSeparator}$name';
}

/// 托管 Cookie 文件的路径：客户端数据目录下的 cookies.txt。
String managedCookiesPath() =>
    '${appDataDir().path}${Platform.pathSeparator}cookies.txt';

/// 找当前可用的 yt-dlp：用户指定路径 → PAVL 下载的那份 → exe 同级目录。
String? resolveYtDlpExecutable(AppStore store) {
  final custom = store.ytdlpPath.trim();
  if (custom.isNotEmpty && File(custom).existsSync()) return custom;
  final managed = managedYtDlpPath();
  if (File(managed).existsSync()) return managed;
  final beside = File(
    '${File(Platform.resolvedExecutable).parent.path}${Platform.pathSeparator}'
    '${Platform.isWindows ? 'yt-dlp.exe' : 'yt-dlp'}',
  );
  if (beside.existsSync()) return beside.path;
  return null;
}

/// 读取 yt-dlp 版本号；读不到返回 null。
Future<String?> readYtDlpVersion(String executable) async {
  try {
    final result = await Process.run(
      executable,
      const ['--version'],
      runInShell: false,
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
    ).timeout(const Duration(seconds: 8));
    if (result.exitCode != 0) return null;
    final lines = (result.stdout as String).trim().split('\n');
    final first = lines.isEmpty ? '' : lines.first.trim();
    return first.isEmpty ? null : first;
  } catch (_) {
    return null;
  }
}

// ---------------------------------------------------------------------------
// Cookie 文件
// ---------------------------------------------------------------------------

/// Cookie 文本规范化结果。
class CookieNormalizeResult {
  const CookieNormalizeResult.ok(this.content) : error = null;
  const CookieNormalizeResult.fail(this.error) : content = null;

  final String? content;
  final String? error;

  bool get isValid => content != null;
}

/// 把用户提供的内容规范成 Netscape 格式。
///
/// 支持完整的 cookies.txt（Netscape 格式）内容，也支持浏览器请求头里的
/// `name=value; ...` 形式（后者需要提供 [domain]）。明确不支持账号密码。
CookieNormalizeResult normalizeCookieText(String raw, {String? domain}) {
  var text = raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  if (text.startsWith('\uFEFF')) text = text.substring(1);
  text = text.trim();
  if (text.isEmpty) return const CookieNormalizeResult.fail('Cookie 内容为空。');

  final netscapeLines = <String>[];
  for (final rawLine in text.split('\n')) {
    final line = rawLine.trim();
    if (line.isEmpty) continue;
    var check = line;
    if (line.startsWith('#HttpOnly_')) {
      check = line.substring('#HttpOnly_'.length);
    } else if (line.startsWith('#')) {
      continue;
    }
    final fields = check.split('\t');
    if (fields.length < 7) continue;
    final host = fields[0].trim();
    final name = fields[5].trim();
    if (host.isEmpty || name.isEmpty) continue;
    if (int.tryParse(fields[4].trim()) == null) continue;
    netscapeLines.add(line);
  }
  if (netscapeLines.isNotEmpty) {
    return CookieNormalizeResult.ok(
      '# Netscape HTTP Cookie File\n${netscapeLines.join('\n')}\n',
    );
  }

  // 当作 Cookie 请求头解析。
  var header = text;
  header = header.replaceFirst(
    RegExp(r'^\s*cookie\s*:\s*', caseSensitive: false),
    '',
  );
  header = header.replaceAll('\n', ';');
  final pairs = <List<String>>[];
  for (final part in header.split(';')) {
    final item = part.trim();
    if (item.isEmpty) continue;
    final eq = item.indexOf('=');
    if (eq <= 0) continue;
    final name = item.substring(0, eq).trim();
    final value = item.substring(eq + 1).trim();
    if (name.isEmpty || value.isEmpty) continue;
    pairs.add([name, value]);
  }
  if (pairs.isEmpty) {
    return const CookieNormalizeResult.fail(
      '没有识别到有效的 Cookie。请粘贴 cookies.txt 的 Netscape 格式内容，'
      '或 name=value; ... 形式的 Cookie 请求头（不是账号密码）。',
    );
  }
  final rawDomain = (domain ?? '').trim();
  if (rawDomain.isEmpty) {
    return const CookieNormalizeResult.fail(
      '粘贴的是 Cookie 请求头，需要同时填写适用域名（例如 .bilibili.com）。',
    );
  }
  if (rawDomain.contains(RegExp(r'\s')) ||
      rawDomain.contains(';') ||
      rawDomain.contains('/')) {
    return const CookieNormalizeResult.fail('域名格式不对：请填写类似 .bilibili.com 的域名。');
  }
  final isIp = RegExp(r'^\d+(\.\d+){3}$').hasMatch(rawDomain);
  final host = rawDomain.startsWith('.') || rawDomain == 'localhost' || isIp
      ? rawDomain
      : '.$rawDomain';
  final lines = <String>[];
  for (final pair in pairs) {
    lines.add('$host\tTRUE\t/\tTRUE\t0\t${pair[0]}\t${pair[1]}');
  }
  return CookieNormalizeResult.ok(
    '# Netscape HTTP Cookie File\n${lines.join('\n')}\n',
  );
}

/// 托管 Cookie 文件的摘要信息。
class CookieStatus {
  const CookieStatus({
    this.count = 0,
    this.earliestExpiry,
    this.sessionCount = 0,
    this.expiredCount = 0,
  });

  /// 有效 Cookie 条数。
  final int count;

  /// 最早的未来过期时间（只统计尚未过期的非会话 Cookie）。
  final DateTime? earliestExpiry;

  /// 会话 Cookie（expiry=0）条数。
  final int sessionCount;

  /// 已过期条数。
  final int expiredCount;

  bool get hasCookies => count > 0;

  bool expiringSoon(DateTime now, {int days = 7}) {
    final expiry = earliestExpiry;
    return expiry != null &&
        expiry.isAfter(now) &&
        expiry.difference(now) <= Duration(days: days);
  }
}

/// 解析 cookies.txt 内容的状态。
CookieStatus parseCookieStatus(String content, {DateTime? now}) {
  final current = now ?? DateTime.now();
  var count = 0;
  var sessionCount = 0;
  var expiredCount = 0;
  DateTime? earliest;
  for (final rawLine in const LineSplitter().convert(content)) {
    var line = rawLine.trim();
    if (line.isEmpty) continue;
    if (line.startsWith('#HttpOnly_')) {
      line = line.substring('#HttpOnly_'.length);
    } else if (line.startsWith('#')) {
      continue;
    }
    final fields = line.split('\t');
    if (fields.length < 7) continue;
    final host = fields[0].trim();
    final name = fields[5].trim();
    if (host.isEmpty || name.isEmpty) continue;
    final expiry = int.tryParse(fields[4].trim());
    if (expiry == null) continue;
    count++;
    if (expiry <= 0) {
      sessionCount++;
      continue;
    }
    final time = DateTime.fromMillisecondsSinceEpoch(expiry * 1000);
    if (!time.isAfter(current)) {
      expiredCount++;
      continue;
    }
    if (earliest == null || time.isBefore(earliest)) earliest = time;
  }
  return CookieStatus(
    count: count,
    earliestExpiry: earliest,
    sessionCount: sessionCount,
    expiredCount: expiredCount,
  );
}

String _formatDate(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

/// 设置页显示的 Cookie 状态文案。
String cookieStatusText(CookieStatus status, {DateTime? now}) {
  if (!status.hasCookies) return '未导入 Cookie 文件';
  final current = now ?? DateTime.now();
  if (status.expiredCount >= status.count) {
    return 'Cookie 已过期，请重新导出 cookies.txt';
  }
  final parts = <String>[];
  final earliest = status.earliestExpiry;
  if (earliest != null) {
    parts.add('已启用，最早于 ${_formatDate(earliest)} 过期');
    if (status.expiringSoon(current)) parts.add('即将过期，建议重新导出');
  } else {
    parts.add('已启用，会话 Cookie（0=会话级）');
  }
  if (earliest != null && status.sessionCount > 0) {
    parts.add('部分会话 Cookie（0=会话级）');
  }
  if (status.expiredCount > 0) parts.add('含 ${status.expiredCount} 条已过期');
  return parts.join('，');
}

/// 是否需要以警告色提醒（已过期 / 即将过期 / 含过期条目）。
bool cookieStatusNeedsAttention(CookieStatus status, {DateTime? now}) {
  if (!status.hasCookies) return false;
  final current = now ?? DateTime.now();
  return status.expiredCount > 0 || status.expiringSoon(current);
}

/// 读取托管 Cookie 文件的状态（文件不存在视为未导入）。
CookieStatus readManagedCookieStatus({DateTime? now}) {
  try {
    final file = File(managedCookiesPath());
    if (!file.existsSync()) return const CookieStatus();
    return parseCookieStatus(file.readAsStringSync(), now: now);
  } catch (_) {
    return const CookieStatus();
  }
}

/// 写入托管 Cookie 文件（已规范化的 Netscape 文本）。
Future<void> writeManagedCookies(String normalizedContent) async {
  final file = File(managedCookiesPath());
  await file.parent.create(recursive: true);
  await file.writeAsString(normalizedContent, flush: true);
  if (!Platform.isWindows) {
    try {
      await Process.run('chmod', ['600', file.path]);
    } catch (_) {}
  }
}

/// 清除托管 Cookie 文件。
Future<void> clearManagedCookies() async {
  final file = File(managedCookiesPath());
  if (await file.exists()) await file.delete();
}

// ---------------------------------------------------------------------------
// yt-dlp 下载
// ---------------------------------------------------------------------------

/// 当前平台的 yt-dlp 官方可执行文件名。
String ytDlpAssetName() {
  if (Platform.isWindows) return 'yt-dlp.exe';
  if (Platform.isMacOS) return 'yt-dlp_macos';
  if (Platform.isLinux) return 'yt-dlp_linux';
  throw const YtDlpDownloadException('当前平台不支持自动下载 yt-dlp，请手动指定路径。');
}

/// 自动从 GitHub Release 下载 yt-dlp 到数据目录，并校验 SHA-256。
Future<String> downloadYtDlp({
  void Function(int received, int total)? onProgress,
}) async {
  final asset = ytDlpAssetName();
  final target = managedYtDlpPath();
  await Directory(File(target).parent.path).create(recursive: true);
  const directBase =
      'https://github.com/yt-dlp/yt-dlp/releases/latest/download';
  // 校验文件很小，优先从 GitHub 直接取；二进制优先走国内镜像，直连兜底。
  const sumBases = <String>[
    directBase,
    'https://ghproxy.net/https://github.com/yt-dlp/yt-dlp/releases/latest/download',
    'https://gh-proxy.com/https://github.com/yt-dlp/yt-dlp/releases/latest/download',
    'https://ghfast.top/https://github.com/yt-dlp/yt-dlp/releases/latest/download',
  ];
  const assetBases = <String>[
    'https://ghproxy.net/https://github.com/yt-dlp/yt-dlp/releases/latest/download',
    'https://gh-proxy.com/https://github.com/yt-dlp/yt-dlp/releases/latest/download',
    directBase,
    'https://ghfast.top/https://github.com/yt-dlp/yt-dlp/releases/latest/download',
  ];
  String? sumsText;
  Object? lastError;
  for (final base in sumBases) {
    try {
      sumsText = await _fetchText('$base/SHA2-256SUMS');
      break;
    } catch (error) {
      lastError = error;
    }
  }
  if (sumsText == null) {
    throw YtDlpDownloadException('无法获取 yt-dlp 校验文件（SHA2-256SUMS）：$lastError');
  }
  final expected = _parseChecksums(sumsText)[asset];
  if (expected == null) {
    throw YtDlpDownloadException('校验文件里没有 $asset 的哈希，无法校验下载内容。');
  }
  for (final base in assetBases) {
    try {
      final url = '$base/$asset';
      var done = false;
      try {
        // 分块并发下载，单连接慢时也能跑满带宽。
        await _downloadRangeParallel(url, target, expected, onProgress: onProgress);
        done = true;
      } on _RangeUnsupported {
        done = false;
      }
      if (!done) {
        final part = File('$target.part');
        if (await part.exists()) await part.delete();
        try {
          await _downloadFile(url, part, onProgress: onProgress);
          final digest = await sha256.bind(part.openRead()).first;
          if (digest.toString() != expected) {
            throw const YtDlpDownloadException('下载的 yt-dlp 校验失败（内容不完整或被篡改），请重试。');
          }
          final existing = File(target);
          if (await existing.exists()) await existing.delete();
          await part.rename(target);
        } finally {
          if (await part.exists()) {
            try {
              await part.delete();
            } catch (_) {}
          }
        }
      }
      if (!Platform.isWindows) {
        try {
          await Process.run('chmod', ['+x', target]);
        } catch (_) {}
      }
      return target;
    } catch (error) {
      lastError = error;
      if (error is YtDlpDownloadException && error.message.contains('校验失败')) {
        rethrow;
      }
    }
  }
  throw YtDlpDownloadException('下载 yt-dlp 失败：$lastError');
}

Future<String> _fetchText(String url) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  try {
    final request = await client
        .getUrl(Uri.parse(url))
        .timeout(const Duration(seconds: 20));
    request.headers.set(HttpHeaders.userAgentHeader, 'PAVL');
    request.followRedirects = true;
    request.maxRedirects = 8;
    final response = await request.close().timeout(const Duration(seconds: 30));
    if (response.statusCode != 200) {
      await response.drain<void>();
      throw YtDlpDownloadException('HTTP ${response.statusCode}');
    }
    return await response
        .transform(utf8.decoder)
        .join()
        .timeout(const Duration(seconds: 30));
  } finally {
    client.close(force: true);
  }
}

Future<void> _downloadFile(
  String url,
  File target, {
  void Function(int received, int total)? onProgress,
}) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  IOSink? sink;
  try {
    final request = await client
        .getUrl(Uri.parse(url))
        .timeout(const Duration(seconds: 20));
    request.headers.set(HttpHeaders.userAgentHeader, 'PAVL');
    request.followRedirects = true;
    request.maxRedirects = 8;
    final response = await request.close().timeout(const Duration(seconds: 30));
    if (response.statusCode != 200) {
      await response.drain<void>();
      throw YtDlpDownloadException('HTTP ${response.statusCode}');
    }
    final total = response.contentLength;
    var received = 0;
    sink = target.openWrite();
    await for (final chunk in response.timeout(const Duration(seconds: 20))) {
      sink.add(chunk);
      received += chunk.length;
      onProgress?.call(received, total);
    }
    await sink.flush();
    await sink.close();
    sink = null;
  } catch (error) {
    if (error is YtDlpDownloadException) rethrow;
    throw YtDlpDownloadException('$error');
  } finally {
    if (sink != null) {
      try {
        await sink.close();
      } catch (_) {}
    }
    client.close(force: true);
  }
}


class _RangeUnsupported implements Exception {
  const _RangeUnsupported();
}

/// 分段并发下载并校验 SHA-256；服务器不支持 Range 时抛 [_RangeUnsupported]。
Future<void> _downloadRangeParallel(
  String url,
  String targetPath,
  String expectedHash, {
  void Function(int received, int total)? onProgress,
}) async {
  final uri = Uri.parse(url);
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 12)
    ..maxConnectionsPerHost = 16;
  final target = File(targetPath);
  final partsDir = Directory('$targetPath.parts');
  final merged = File('$targetPath.merging');
  try {
    final probeReq = await client
        .getUrl(uri)
        .timeout(const Duration(seconds: 15));
    probeReq.headers.set(HttpHeaders.userAgentHeader, 'PAVL');
    probeReq.headers.set(HttpHeaders.rangeHeader, 'bytes=0-0');
    probeReq.followRedirects = true;
    probeReq.maxRedirects = 8;
    final probe = await probeReq.close().timeout(const Duration(seconds: 20));
    final status = probe.statusCode;
    final contentRange = probe.headers.value(HttpHeaders.contentRangeHeader);
    await probe.listen((_) {}).cancel();
    if (status != 206 || contentRange == null) {
      throw const _RangeUnsupported();
    }
    final match = RegExp(r'/(\d+)$').firstMatch(contentRange.trim());
    final total = int.tryParse(match?.group(1) ?? '');
    if (total == null || total < 2 * 1024 * 1024) {
      throw const _RangeUnsupported();
    }
    const chunkCount = 8;
    final chunkSize = (total / chunkCount).ceil();
    if (await partsDir.exists()) await partsDir.delete(recursive: true);
    await partsDir.create(recursive: true);
    final written = List<int>.filled(chunkCount, 0);
    void report() {
      final received = written.fold<int>(0, (sum, value) => sum + value);
      onProgress?.call(received, total);
    }

    final tasks = <Future<void>>[];
    for (var i = 0; i < chunkCount; i++) {
      final start = i * chunkSize;
      final end = (start + chunkSize > total ? total : start + chunkSize) - 1;
      final expectedLen = end - start + 1;
      if (expectedLen <= 0) continue;
      final file = File('${partsDir.path}${Platform.pathSeparator}$i.part');
      tasks.add(() async {
        for (var attempt = 0; attempt < 4; attempt++) {
          try {
            final req = await client
                .getUrl(uri)
                .timeout(const Duration(seconds: 15));
            req.headers.set(HttpHeaders.userAgentHeader, 'PAVL');
            req.headers.set(HttpHeaders.rangeHeader, 'bytes=$start-$end');
            req.followRedirects = true;
            req.maxRedirects = 8;
            final resp = await req.close().timeout(const Duration(seconds: 20));
            if (resp.statusCode != 206) {
              await resp.drain<void>();
              throw StateError('HTTP ${resp.statusCode}');
            }
            final sink = file.openWrite();
            var got = 0;
            try {
              await for (final chunk
                  in resp.timeout(const Duration(seconds: 20))) {
                sink.add(chunk);
                got += chunk.length;
                written[i] = got > expectedLen ? expectedLen : got;
                report();
              }
              await sink.flush();
            } finally {
              await sink.close();
            }
            if (got != expectedLen) {
              throw StateError('分块不完整（$got/$expectedLen）');
            }
            written[i] = expectedLen;
            report();
            return;
          } catch (error) {
            written[i] = 0;
            if (attempt == 3) rethrow;
            await Future<void>.delayed(
              Duration(milliseconds: 400 * (attempt + 1)),
            );
          }
        }
      }());
    }
    await Future.wait(tasks);
    if (await merged.exists()) await merged.delete();
    final sink = merged.openWrite();
    try {
      for (var i = 0; i < chunkCount; i++) {
        final part = File('${partsDir.path}${Platform.pathSeparator}$i.part');
        if (await part.exists()) await sink.addStream(part.openRead());
      }
      await sink.flush();
    } finally {
      await sink.close();
    }
    if (await merged.length() != total) {
      throw StateError('下载不完整（${await merged.length()}/$total 字节）');
    }
    final digest = await sha256.bind(merged.openRead()).first;
    if (digest.toString() != expectedHash) {
      throw const YtDlpDownloadException('下载的 yt-dlp 校验失败（内容不完整或被篡改），请重试。');
    }
    if (await target.exists()) await target.delete();
    await merged.rename(targetPath);
  } finally {
    client.close(force: true);
    try {
      if (await partsDir.exists()) await partsDir.delete(recursive: true);
    } catch (_) {}
    try {
      if (await merged.exists()) await merged.delete();
    } catch (_) {}
  }
}

Map<String, String> _parseChecksums(String text) {
  final result = <String, String>{};
  for (final line in const LineSplitter().convert(text)) {
    final trimmed = line.trim();
    if (trimmed.isEmpty) continue;
    final parts = trimmed.split(RegExp(r'\s+'));
    if (parts.length < 2) continue;
    var name = parts.last;
    if (name.startsWith('*')) name = name.substring(1);
    result[name] = parts.first.toLowerCase();
  }
  return result;
}

// ---------------------------------------------------------------------------
// 解析
// ---------------------------------------------------------------------------

/// 一次 yt-dlp 进程执行结果（测试可注入）。
class YtDlpProcessResult {
  const YtDlpProcessResult(this.exitCode, this.stdout, this.stderr);

  final int exitCode;
  final String stdout;
  final String stderr;
}

/// 执行 yt-dlp 的抽象，正式实现见 [_runYtDlp]。
typedef YtDlpRunner = Future<YtDlpProcessResult> Function(
  String executable,
  List<String> args,
);

Future<YtDlpProcessResult> _runYtDlp(String executable, List<String> args) async {
  final Process process;
  try {
    process = await Process.start(
      executable,
      args,
      runInShell: false,
      environment: {
        ...Platform.environment,
        'PYTHONIOENCODING': 'utf-8',
        'PYTHONUTF8': '1',
      },
    );
  } catch (error) {
    throw StreamResolveException('无法启动 yt-dlp：$error');
  }
  final stdoutFuture = process.stdout.transform(utf8.decoder).join();
  final stderrFuture = process.stderr.transform(utf8.decoder).join();
  final int exitCode;
  try {
    exitCode = await process.exitCode.timeout(const Duration(seconds: 30));
  } on TimeoutException {
    process.kill();
    throw const StreamResolveException('yt-dlp 解析超时（30 秒），请检查网络后重试。');
  }
  final stdout = await stdoutFuture;
  final stderr = await stderrFuture;
  return YtDlpProcessResult(exitCode, stdout, stderr);
}

String? _asString(Object? value) => value is String ? value : null;

double? _asNum(Object? value) {
  if (value is num) return value.toDouble();
  if (value is String) return double.tryParse(value);
  return null;
}

int? _asInt(Object? value) {
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value);
  return null;
}

int _videoCodecRank(Map<String, Object?> format) {
  final codec = (_asString(format['vcodec']) ?? '').toLowerCase();
  if (codec.startsWith('avc') || codec.contains('h264')) return 3;
  if (codec.startsWith('hev') || codec.startsWith('hvc')) return 2;
  if (codec.startsWith('av01')) return 1;
  return 0;
}

int _compareVideo(Map<String, Object?> a, Map<String, Object?> b) {
  final heightCompare =
      (_asInt(a['height']) ?? 0).compareTo(_asInt(b['height']) ?? 0);
  if (heightCompare != 0) return heightCompare;
  final fpsCompare =
      (_asNum(a['fps']) ?? 0).compareTo(_asNum(b['fps']) ?? 0);
  if (fpsCompare != 0) return fpsCompare;
  final codecCompare =
      _videoCodecRank(a).compareTo(_videoCodecRank(b));
  if (codecCompare != 0) return codecCompare;
  return (_asNum(a['tbr']) ?? 0).compareTo(_asNum(b['tbr']) ?? 0);
}

int _audioCodecRank(Map<String, Object?> format) {
  final codec = (_asString(format['acodec']) ?? '').toLowerCase();
  if (codec.startsWith('mp4a') || codec.contains('aac')) return 3;
  if (codec.startsWith('opus')) return 2;
  if (codec.startsWith('vorbis')) return 1;
  return 0;
}

int _compareAudio(Map<String, Object?> a, Map<String, Object?> b) {
  final rankCompare = _audioCodecRank(a).compareTo(_audioCodecRank(b));
  if (rankCompare != 0) return rankCompare;
  final abrA = _asNum(a['abr']) ?? _asNum(a['tbr']) ?? 0;
  final abrB = _asNum(b['abr']) ?? _asNum(b['tbr']) ?? 0;
  return abrA.compareTo(abrB);
}

/// 解析 yt-dlp 的 JSON 输出，选出可播放的音视频地址。
ResolvedMedia parseYtDlpInfo(Map<String, Object?> info) {
  final rawTitle = _asString(info['title']);
  final title = (rawTitle == null || rawTitle.trim().isEmpty)
      ? '网络视频'
      : rawTitle.trim();
  final isLive = info['is_live'] == true || _asString(info['live_status']) == 'is_live';
  final formats = <Map<String, Object?>>[];
  final rawFormats = info['formats'];
  if (rawFormats is List) {
    for (final item in rawFormats) {
      if (item is! Map) continue;
      final format = item.cast<String, Object?>();
      final url = _asString(format['url']);
      if (url == null || url.isEmpty) continue;
      final ext = (_asString(format['ext']) ?? '').toLowerCase();
      final note = (_asString(format['format_note']) ?? '').toLowerCase();
      if (ext == 'mhtml' || note.contains('storyboard')) continue;
      formats.add(format);
    }
  }
  if (formats.isEmpty) {
    final url = _asString(info['url']);
    if (url == null || url.isEmpty) {
      throw const StreamResolveException('yt-dlp 没有返回可播放的媒体地址。');
    }
    formats.add(<String, Object?>{...info, 'url': url});
  }
  bool hasVideo(Map<String, Object?> f) {
    final codec = _asString(f['vcodec']);
    return codec != null && codec != 'none';
  }

  bool hasAudio(Map<String, Object?> f) {
    final codec = _asString(f['acodec']);
    return codec != null && codec != 'none';
  }

  final videoOnly = formats.where((f) => hasVideo(f) && !hasAudio(f)).toList();
  final audioOnly = formats.where((f) => !hasVideo(f) && hasAudio(f)).toList();
  final combined = formats.where((f) => hasVideo(f) && hasAudio(f)).toList();
  Map<String, Object?>? bestOf(
    List<Map<String, Object?>> list,
    int Function(Map<String, Object?>, Map<String, Object?>) compare,
  ) {
    if (list.isEmpty) return null;
    return list.reduce((a, b) => compare(a, b) >= 0 ? a : b);
  }

  final bestVideo = bestOf(videoOnly, _compareVideo);
  final bestAudio = bestOf(audioOnly, _compareAudio);
  final bestCombined = bestOf(combined, _compareVideo);
  Map<String, Object?>? video;
  Map<String, Object?>? audio;
  if (isLive) {
    if (bestCombined != null) {
      video = bestCombined;
    } else if (bestVideo != null) {
      video = bestVideo;
      audio = bestAudio;
    }
  } else if (bestVideo != null && bestAudio != null) {
    video = bestVideo;
    audio = bestAudio;
  } else if (bestCombined != null) {
    video = bestCombined;
  } else if (bestVideo != null) {
    video = bestVideo;
  }
  if (video == null) {
    // 编码信息缺失时（某些直连提取器），退回第一个有地址的格式。
    final fallback = formats.firstWhere(
      (f) => (_asString(f['url']) ?? '').isNotEmpty,
      orElse: () => const <String, Object?>{},
    );
    if (fallback.isEmpty) {
      throw const StreamResolveException('没有找到可播放的音视频格式。');
    }
    video = fallback;
    audio = null;
  }
  final videoUrl = _asString(video['url']);
  final audioUrl = audio == null ? null : _asString(audio['url']);
  if (videoUrl == null || videoUrl.isEmpty) {
    throw const StreamResolveException('没有找到可播放的音视频格式。');
  }
  final headers = <String, String>{};
  void mergeHeaders(Object? raw) {
    if (raw is! Map) return;
    raw.forEach((key, value) {
      if (key is String && value is String && key.trim().isNotEmpty) {
        headers[key.trim()] = value;
      }
    });
  }

  mergeHeaders(info['http_headers']);
  mergeHeaders(video['http_headers']);
  if (audio != null) mergeHeaders(audio['http_headers']);
  return ResolvedMedia(
    url: videoUrl,
    audioUrl: (audioUrl == null || audioUrl.isEmpty) ? null : audioUrl,
    title: title,
    headers: Map<String, String>.unmodifiable(headers),
    isLive: isLive,
  );
}

String _lastErrorLine(YtDlpProcessResult result) {
  final source = result.stderr.trim().isNotEmpty ? result.stderr : result.stdout;
  final lines = source
      .split('\n')
      .map((line) => line.trim())
      .where((line) => line.isNotEmpty)
      .toList();
  if (lines.isEmpty) return 'yt-dlp 返回错误';
  final line = redactStreamText(lines.last);
  return line.length <= 200 ? line : '${line.substring(0, 200)}…';
}

/// 把 yt-dlp 的错误输出翻译成可读提示。
String ytDlpErrorMessage(YtDlpProcessResult result) {
  final text = '${result.stderr}\n${result.stdout}'.toLowerCase();
  if (text.contains('sign in') ||
      text.contains('login') ||
      text.contains('log in') ||
      text.contains('registered users') ||
      text.contains('private video') ||
      text.contains('members-only') ||
      text.contains('authentication') ||
      text.contains('cookies')) {
    return '登录状态已失效或该内容需要登录：请重新导入 cookies.txt，或在设置里改用浏览器登录态。';
  }
  if (text.contains('drm')) return '该视频受 DRM 保护，无法播放。';
  if (text.contains('unsupported url')) return 'yt-dlp 不支持这个网站或链接。';
  if (text.contains('no video formats found') ||
      text.contains('requested format is not available')) {
    return '没有找到可播放的音视频格式。';
  }
  if (text.contains('not available in your country') ||
      text.contains('geo')) {
    return '该视频存在地区限制，当前网络无法播放。';
  }
  if (text.contains('unable to extract') ||
      text.contains('failed to extract') ||
      text.contains('unable to download webpage')) {
    return 'yt-dlp 无法解析该页面（站点可能已变更，请更新 yt-dlp 或检查链接）。';
  }
  if (text.contains('timed out') ||
      text.contains('timeout') ||
      text.contains('failed to resolve') ||
      text.contains('temporary failure in name resolution') ||
      text.contains('getaddrinfo') ||
      text.contains('network is unreachable') ||
      text.contains('unable to connect') ||
      text.contains('connection refused') ||
      text.contains('connection reset')) {
    return '无法联网解析该页面（yt-dlp 需要网络连接），请检查网络后重试。';
  }
  return 'yt-dlp 解析失败：${_lastErrorLine(result)}';
}

/// 用 yt-dlp 解析网页地址。
///
/// 浏览器登录态失败时会自动回退到 [cookiesFile]（如果提供了）；两次都失败
/// 时给出明确原因。
Future<ResolvedMedia> resolveWithYtDlp(
  String url, {
  required String executable,
  String? cookiesFile,
  String? browser,
  YtDlpRunner? runner,
}) async {
  final run = runner ?? _runYtDlp;
  const baseArgs = <String>[
    '-J',
    '--no-warnings',
    '--no-playlist',
    '--no-progress',
    '--socket-timeout',
    '15',
  ];
  Future<ResolvedMedia> attempt(List<String> cookieArgs) async {
    final result = await run(
      executable,
      [...baseArgs, ...cookieArgs, '--', url],
    );
    if (result.exitCode != 0) {
      throw StreamResolveException(ytDlpErrorMessage(result));
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(result.stdout);
    } on FormatException {
      throw const StreamResolveException('yt-dlp 返回的解析结果不是合法 JSON，请更新 yt-dlp 后重试。');
    }
    if (decoded is! Map) {
      throw const StreamResolveException('yt-dlp 返回的解析结果格式不正确。');
    }
    return parseYtDlpInfo(decoded.cast<String, Object?>());
  }

  final useBrowser = browser != null && browser.isNotEmpty && browser != 'none';
  final hasCookies = cookiesFile != null && cookiesFile.isNotEmpty;
  if (useBrowser) {
    try {
      return await attempt(['--cookies-from-browser', browser]);
    } on StreamResolveException catch (browserError) {
      if (hasCookies) {
        try {
          final media = await attempt(['--cookies', cookiesFile]);
          return media.withNotice(
            '浏览器登录态读取失败（${browserError.message}），已回退到 cookies.txt。',
          );
        } on StreamResolveException catch (cookieError) {
          throw StreamResolveException(
            '浏览器登录态读取失败（${browserError.message}）；回退 cookies.txt 也失败：${cookieError.message}',
          );
        }
      }
      throw StreamResolveException(
        '浏览器登录态读取失败：${browserError.message}。可改用托管的 cookies.txt 或检查浏览器设置。',
      );
    }
  }
  final cookieArgs = hasCookies ? ['--cookies', cookiesFile] : const <String>[];
  return attempt(cookieArgs);
}

/// 跟随 b23.tv 这类短链拿到最终地址；其它地址原样返回。
Future<String> expandShortLink(String raw) async {
  var uri = Uri.tryParse(raw.trim());
  if (uri == null) return raw;
  for (var hop = 0; hop < 3 && _isShortHost(uri!.host); hop++) {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final request = await client
          .getUrl(uri)
          .timeout(const Duration(seconds: 10));
      request.followRedirects = false;
      request.headers.set(HttpHeaders.userAgentHeader, 'Mozilla/5.0');
      final response = await request.close().timeout(const Duration(seconds: 10));
      final location = response.headers.value(HttpHeaders.locationHeader);
      await response.drain<void>();
      if (location == null || location.isEmpty) return uri.toString();
      uri = uri.resolve(location);
    } catch (_) {
      return raw;
    } finally {
      client.close(force: true);
    }
  }
  return uri.toString();
}

bool _isShortHost(String host) {
  final lower = host.toLowerCase();
  return lower == 'b23.tv' || lower == 'www.b23.tv';
}

/// 完整解析流程：找到 yt-dlp、读取 Cookie 配置、调用解析。
Future<ResolvedMedia> resolveWebStream(
  String rawUrl, {
  required AppStore store,
  YtDlpRunner? runner,
}) async {
  final executable = resolveYtDlpExecutable(store);
  if (executable == null) {
    throw const StreamResolveException(
      '还没有可用的 yt-dlp。请在「设置 → 播放源 → 网络视频解析」中开启并下载 yt-dlp，'
      '或指定已下载的 yt-dlp 路径。',
    );
  }
  final expanded = await expandShortLink(rawUrl);
  final cookieFile = File(managedCookiesPath());
  final hasCookies = await cookieFile.exists();
  return resolveWithYtDlp(
    expanded,
    executable: executable,
    cookiesFile: hasCookies ? cookieFile.path : null,
    browser: store.browserCookies == 'none' ? null : store.browserCookies,
    runner: runner,
  );
}