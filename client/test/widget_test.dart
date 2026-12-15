/// 冒烟测试：跑一些不依赖原生插件的纯逻辑。
///
/// 这里不实例化 [PavlApp]，因为它会在 main 里依赖 window_manager 与
/// media_kit 的原生初始化，单元测试环境没有这些。
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pavl_client/api/pavl_client.dart';
import 'package:pavl_client/util/app_log.dart';

void main() {
  group('redactUri', () {
    test('令牌与 PIN 一律打码', () {
      final uri = Uri.parse(
        'http://192.0.2.10:8765/api/v1/stream?path=a.mkv&token=secret123&pin=246810',
      );
      final redacted = redactUri(uri);
      expect(redacted.contains('secret123'), isFalse);
      expect(redacted.contains('246810'), isFalse);
      // `*` 会被 Uri 编码成 %2A，所以要解码后再比对掩码本身。
      final params =
          Uri.parse(redacted).queryParameters.map((k, v) => MapEntry(k, v));
      expect(params['token'], '***');
      expect(params['pin'], '***');
      // 其它参数原样保留，否则日志看不出请求的是哪个文件。
      expect(redacted.contains('a.mkv'), isTrue);
    });

    test('空令牌不会变成 ***，保持可读', () {
      final redacted = redactUri(Uri.parse('http://host/api?token=&path=x'));
      expect(Uri.parse(redacted).queryParameters['token'], '');
      expect(redacted.contains('path=x'), isTrue);
    });
  });

  // 片库响应有两种形状：0.2.2 及更早的服务端把每个视频直接作为 `items` 里的
  // 一项，没有文件夹收拢；0.2.3 起才改成 `{kind, path, name, root, count,
  // items}` 的行。解析必须两种都吃得下，否则旧服务端下每行会显示成 0 个视频
  // 的文件夹、点开也播不了。
  group('LibraryPage（兼容旧服务端）', () {
    test('旧版扁平条目解析成可播放的视频行', () {
      final page = LibraryPage.fromJson({
        'total': 3,
        'page': 1,
        'pageSize': 100,
        'hasMore': false,
        'items': [
          {
            'path': '测试片库/剧集A/S01E01.mkv',
            'root': '测试片库',
            'size': 1024,
            'kind': 'video',
            'name': 'S01E01.mkv',
            'title': 'S01E01',
            'season': 1,
            'episode': 1,
          },
          {
            'path': '测试片库/剧集A/S01E02.wav',
            'root': '测试片库',
            'size': 2048,
            'kind': 'audio',
            'name': 'S01E02.wav',
            'title': 'S01E02',
          },
          {
            'path': '测试片库/根目录散片.wav',
            'root': '测试片库',
            'size': 4096,
            'kind': 'audio',
            'name': '根目录散片.wav',
            'title': '根目录散片',
          },
        ],
      });
      expect(page.items, hasLength(3));
      for (final group in page.items) {
        expect(group.isDir, isFalse, reason: '旧版条目都是视频，不是文件夹');
        expect(group.count, 1);
        expect(group.items, hasLength(1));
        expect(group.items.first.path, group.path);
        expect(group.path, isNotEmpty);
      }
      expect(page.items.first.items.first.displayTitle, 'S01E01');
      expect(page.items.first.items.first.episode, 1);
      expect(page.items[1].items.first.kind, 'audio');
      // 旧版响应没有 videoTotal，total 就是视频总数。
      expect(page.videoTotal, 3);
      expect(page.firstVideo?.path, '测试片库/剧集A/S01E01.mkv');
    });

    test('新版分组响应保持文件夹展开语义与视频总数', () {
      final page = LibraryPage.fromJson({
        'total': 2,
        'videoTotal': 3,
        'page': 1,
        'pageSize': 100,
        'hasMore': false,
        'items': [
          {
            'kind': 'dir',
            'path': '测试片库/剧集A',
            'name': '剧集A',
            'root': '测试片库',
            'count': 2,
            'items': [
              {'path': '测试片库/剧集A/S01E01.mkv', 'name': 'S01E01.mkv', 'kind': 'video'},
              {'path': '测试片库/剧集A/S01E02.mkv', 'name': 'S01E02.mkv', 'kind': 'video'},
            ],
          },
          {
            'kind': 'video',
            'path': '测试片库/散片.mkv',
            'name': '散片',
            'root': '测试片库',
            'count': 1,
            'items': [
              {'path': '测试片库/散片.mkv', 'name': '散片.mkv', 'kind': 'video'},
            ],
          },
        ],
      });
      expect(page.items[0].isDir, isTrue);
      expect(page.items[0].path, '测试片库/剧集A');
      expect(page.items[0].count, 2);
      expect(page.items[1].isDir, isFalse);
      expect(page.items[1].items.single.path, '测试片库/散片.mkv');
      expect(page.videoTotal, 3);
      expect(page.total, 2);
    });

    test('新版文件夹里的条目不会被误判成旧版扁平项', () {
      final group = LibraryGroup.fromJson({
        'kind': 'video',
        'path': '测试片库/散片.mkv',
        'name': '散片',
        'root': '测试片库',
        'count': 1,
        'items': [
          {'path': '测试片库/散片.mkv', 'name': '散片.mkv', 'kind': 'video'},
        ],
      });
      expect(group.isDir, isFalse);
      expect(group.items, hasLength(1));
      // 旧版与新版都可能有 kind=video，区分依据是带不带嵌套 items。
      expect(group.items.first.kind, 'video');
    });
  });

  group('ProgressRecord', () {
    test('已看比例按位置除以时长', () {
      final record = ProgressRecord(position: 30, duration: 120);
      expect(record.ratio, closeTo(0.25, 1e-9));
    });

    test('时长未知时比例为 0，不能除零', () {
      final record = ProgressRecord(position: 30, duration: 0);
      expect(record.ratio, 0);
    });
  });

  // 「关于 → 许可」读的是随包分发的 assets/LICENSE.txt，而不是安装目录里
  // 的 LICENSE.txt。两份必须逐字相同：一旦有人只改了其中一份，客户端里
  // 展示的条款就和包外那份对不上了。scripts/package.py 打包前也会比一遍。
  group('许可证', () {
    test('assets 里的副本与仓库根 LICENSE 逐字一致', () {
      final repoLicense = File('../LICENSE');
      final assetLicense = File('assets/LICENSE.txt');

      expect(repoLicense.existsSync(), isTrue,
          reason: '找不到仓库根的 LICENSE，工作目录应当在 client/ 下');
      expect(assetLicense.existsSync(), isTrue,
          reason: '找不到 assets/LICENSE.txt，pubspec.yaml 里要登记它');

      final expected = repoLicense.readAsBytesSync();
      final actual = assetLicense.readAsBytesSync();
      expect(actual.length, expected.length,
          reason: '两份许可证长度不同');
      expect(actual, equals(expected), reason: '两份许可证内容不同');
    });
  });
}
