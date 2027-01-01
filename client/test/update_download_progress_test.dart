/// 分块下载进度的回归测试。
///
/// 0.2.8 里某块中途失败重试时，进度按增量累加，失败那次已计的字节没有
/// 清零，显示会超过包总大小（例如 77.7 MB / 74.1 MB）。修复后回调改为
/// 「本次尝试已写入的绝对字节数」。这里起一个本地 HTTP 服务，在其中
/// 一块的第一次请求时只发一半就断开，逼出重试路径，断言：
///   - 任何采样点的进度都不超过总大小，最终进度等于总大小；
///   - 同一块确实被请求了两次（真的走了重试）；
///   - 合并出的文件与原始内容逐字节一致。
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pavl_client/core/update_service.dart';

void main() {
  test('分块中途失败重试时进度不超过总大小，最终文件完整', () async {
    // ≥ 4 MB 才会走分块路径（见 UpdateService.download 的 canSplit）。
    const total = 4 * 1024 * 1024;
    final body = Uint8List(total);
    for (var i = 0; i < total; i++) {
      body[i] = i % 251;
    }

    final chunkSize = (total / 8).ceil(); // concurrency 默认 8
    final faultStart = 2 * chunkSize;
    final faultRange = 'bytes=$faultStart-${faultStart + chunkSize - 1}';
    var faultUsed = false;
    final requests = <String>[];

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      try {
        final range =
            request.headers.value(HttpHeaders.rangeHeader) ?? '';
        requests.add(range);
        if (range == 'bytes=0-0') {
          // Range 能力探测。
          final response = request.response..statusCode = 206;
          response.contentLength = 1;
          response.add([body[0]]);
          await response.close();
          return;
        }
        final match = RegExp(r'bytes=(\d+)-(\d+)').firstMatch(range);
        final start = int.parse(match!.group(1)!);
        final end = int.parse(match.group(2)!);
        final length = end - start + 1;
        if (start == faultStart && !faultUsed) {
          // 第一次请求：只发一半就断开，逼出重试。
          faultUsed = true;
          final response = request.response..statusCode = 206;
          response.contentLength = length;
          response.add(body.sublist(start, start + length ~/ 2));
          await response.flush();
          await response.close();
          return;
        }
        final response = request.response..statusCode = 206;
        response.contentLength = length;
        response.add(body.sublist(start, end + 1));
        await response.close();
      } catch (_) {
        // 客户端半途断开会让这边抛「对端已关闭」，不影响测试目标。
        try {
          await request.response.close();
        } catch (_) {}
      }
    });

    final service = UpdateService();
    final dir = await Directory.systemTemp.createTemp('pavl_update_test_');
    final sampled = <int>[];
    try {
      final asset = ReleaseAsset(
        name: 'sample.zip',
        downloadUrl: Uri.parse('http://127.0.0.1:${server.port}/sample.zip'),
        size: total,
      );
      final file = await service.download(
        asset,
        directory: dir,
        onProgress: (progress) => sampled.add(progress.received),
      );
      expect(await file.length(), total);
      expect(await file.readAsBytes(), body);

      // 修复点：任何采样（包括最终强制上报）都不超过总大小。
      for (final received in sampled) {
        expect(received, lessThanOrEqualTo(total),
            reason: '进度超过总大小：${sampled.join(", ")}');
      }
      expect(sampled.last, total);

      // 确认真的走到了重试路径。
      final faultRequests =
          requests.where((r) => r == faultRange).length;
      expect(faultRequests, greaterThanOrEqualTo(2),
          reason: '未触发分块重试，测试没有覆盖到目标路径');
    } finally {
      // close() 是同步方法，直接调用。
      service.close();
      await server.close(force: true);
      await dir.delete(recursive: true);
    }
  });
}
