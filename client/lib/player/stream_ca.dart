/// 随包 CA 根证书的提取。
///
/// Windows 随包的 libmpv 走 libcurl/OpenSSL，默认找不到可用的系统根证书，
/// 直接播放 HTTPS 流会报 TLS 证书校验失败。这里把随包分发的 Mozilla CA
/// 根证书（curl.se `cacert.pem`，MPL-2.0）释放到应用数据目录，再把路径交给
/// mpv 的 `tls-ca-file` 选项；文件只在不存在或内容不同时才重写。
library;

import 'dart:io';

import 'package:flutter/services.dart';

import '../store/app_store.dart';
import '../util/app_log.dart';

/// CA 证书在 Flutter 资源里的路径。
const String streamCaBundleAsset = 'assets/stream/cacert.pem';

/// 确保 CA 证书文件可用，返回可传给 mpv `tls-ca-file` 的本地路径。
///
/// 提取失败返回 null（日志会记录原因），播放仍会尝试用系统默认证书。
Future<String?> ensureStreamCaBundle() async {
  try {
    final dir = Directory(
      '${appDataDir().path}${Platform.pathSeparator}stream',
    );
    final file = File('${dir.path}${Platform.pathSeparator}cacert.pem');
    final data = await rootBundle.load(streamCaBundleAsset);
    final bytes = data.buffer.asUint8List(
      data.offsetInBytes,
      data.lengthInBytes,
    );
    if (await file.exists() && await file.length() == bytes.length) {
      final existing = await file.readAsBytes();
      if (_sameBytes(existing, bytes)) return file.path;
    }
    await dir.create(recursive: true);
    await file.writeAsBytes(bytes, flush: true);
    return file.path;
  } catch (error) {
    logLine('play', '提取随包 CA 证书失败：$error');
    return null;
  }
}

bool _sameBytes(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
