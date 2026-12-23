/// 冒烟测试：跑一些不依赖原生插件的纯逻辑。
///
/// 这里不实例化 [PavlApp]，因为它会在 main 里依赖 window_manager 与
/// media_kit 的原生初始化，单元测试环境没有这些。
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pavl_client/api/pavl_client.dart';
import 'package:pavl_client/player/audio_balance.dart';
import 'package:pavl_client/player/folder_playlist.dart';
import 'package:pavl_client/store/app_store.dart';
import 'package:pavl_client/ui/widgets/control_bar.dart';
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

  // 播放页的「上一个 / 下一个」与播完自动连播都依赖按同目录视频顺序建出的
  // 播放列表：目录与音频不进列表，顺序沿用服务端列目录给的顺序。
  group('FolderPlaylist', () {
    List<BrowseEntry> entries() => [
          BrowseEntry(name: '子目录', path: 'media/剧/子目录', isDir: true),
          BrowseEntry(name: '01.mp4', path: 'media/剧/01.mp4', isDir: false, kind: 'video'),
          BrowseEntry(name: '02.mp4', path: 'media/剧/02.mp4', isDir: false, kind: 'video'),
          BrowseEntry(name: '原声.wav', path: 'media/剧/原声.wav', isDir: false, kind: 'audio'),
          BrowseEntry(name: '10.mp4', path: 'media/剧/10.mp4', isDir: false, kind: 'video'),
        ];

    test('只收视频并按服务端顺序排好', () {
      final list = FolderPlaylist.fromBrowse(entries(), 'media/剧/02.mp4');
      expect(list.paths, ['media/剧/01.mp4', 'media/剧/02.mp4', 'media/剧/10.mp4']);
      expect(list.index, 1);
      expect(list.hasPrevious, isTrue);
      expect(list.hasNext, isTrue);
      expect(list.previousPath, 'media/剧/01.mp4');
      expect(list.nextPath, 'media/剧/10.mp4');
      expect(list.nameOf('media/剧/10.mp4'), '10.mp4');
    });

    test('第一个没有上一个，最后一个没有下一个', () {
      final first = FolderPlaylist.fromBrowse(entries(), 'media/剧/01.mp4');
      expect(first.hasPrevious, isFalse);
      expect(first.previousPath, isNull);
      expect(first.nextPath, 'media/剧/02.mp4');

      final last = FolderPlaylist.fromBrowse(entries(), 'media/剧/10.mp4');
      expect(last.hasNext, isFalse);
      expect(last.nextPath, isNull);
      expect(last.previousPath, 'media/剧/02.mp4');
    });

    test('切换当前项后上一个下一个随之更新', () {
      final first = FolderPlaylist.fromBrowse(entries(), 'media/剧/01.mp4');
      final moved = first.withCurrent('media/剧/02.mp4');
      expect(moved.index, 1);
      expect(moved.nextPath, 'media/剧/10.mp4');
      expect(moved.withCurrent('不在列表里.mp4').index, 1);
    });

    test('目录里只有一个视频时没有下一个', () {
      final only = FolderPlaylist.fromBrowse(
        [BrowseEntry(name: 'only.mp4', path: 'media/only.mp4', isDir: false, kind: 'video')],
        'media/only.mp4',
      );
      expect(only.hasPrevious, isFalse);
      expect(only.hasNext, isFalse);
      expect(only.nextPath, isNull);
    });

    test('当前项不在视频列表里时没有上一个下一个', () {
      final missing = FolderPlaylist.fromBrowse(entries(), 'media/不在.mp4');
      expect(missing.index, -1);
      expect(missing.hasPrevious, isFalse);
      expect(missing.hasNext, isFalse);
    });

    test('父目录与文件名', () {
      expect(parentFolderOf('media/剧/01.mp4'), 'media/剧');
      expect(parentFolderOf('散片.mp4'), '');
      expect(fileNameOf('media/剧/01.mp4'), '01.mp4');
      expect(fileNameOf('散片.mp4'), '散片.mp4');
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

  // 音量面板的读数在 Windows 高 DPI + 系统文字放大下曾把「100」折成两行
  // （固定 32 逻辑像素放不下放大后的三位数）。这里用与桌面端一致的高像素比
  // 和接近 Windows 150% 文字缩放，确认 100 不折行且读数宽度会随字号撑开。
  group('音量读数', () {
    Future<Size> measure(
      WidgetTester tester, {
      required int volume,
      required double textScale,
    }) async {
      tester.view.physicalSize = const Size(1600, 800);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(
              size: const Size(1600, 800),
              devicePixelRatio: 2.0,
              textScaler: TextScaler.linear(textScale),
            ),
            child: Scaffold(
              body: Center(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [VolumeReadout(volume: volume.toDouble())],
                ),
              ),
            ),
          ),
        ),
      );
      return tester.getSize(find.byType(VolumeReadout));
    }

    testWidgets('100 在高分屏与放大字号下仍单行显示', (tester) async {
      final size = await measure(tester, volume: 100, textScale: 1.5);
      // fontSize 12 × 1.5 = 18，行高约 21；单行高度不会再乘出第二行。
      expect(size.height, lessThan(32), reason: '100 折成了两行：$size');
      expect(size.width, greaterThanOrEqualTo(32), reason: '读数没有最小宽度占位：$size');
    });

    testWidgets('字号放大后读数宽度撑开，不依赖固定宽度', (tester) async {
      final normal = await measure(tester, volume: 100, textScale: 1.0);
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      final enlarged = await measure(tester, volume: 100, textScale: 2.0);
      expect(enlarged.width, greaterThan(normal.width),
          reason: '固定宽度会在放大字号下把数字挤出/折行（normal=$normal enlarged=$enlarged）');
      expect(enlarged.height, lessThan(48), reason: '放大两倍仍应单行：$enlarged');
    });
  });

  // 音量是每台设备记一次、所有视频共用的本机设置：新视频新建 Player 后
  // 应沿用上次调整的大小，而不是回到 libmpv 默认的 100。旧配置里没有
  // volume 这一项时要平滑迁移到 100，坏值不能把滑块弄崩。
  group('音量持久化', () {
    late Directory tmp;
    late File file;

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('pavl_volume_test_');
      file = File('${tmp.path}${Platform.pathSeparator}client.json');
    });

    tearDown(() async {
      if (await tmp.exists()) await tmp.delete(recursive: true);
    });

    test('旧配置没有 volume 时默认 100', () async {
      await file.writeAsString(jsonEncode({'deviceId': 'dev-1', 'deviceName': 'n'}));
      final store = await AppStore.loadFromFile(file);
      expect(store.volume, 100.0);
    });

    test('坏值、越界与 NaN 都规整到安全范围', () {
      expect(normalizeVolume('loud'), 100.0);
      expect(normalizeVolume(null), 100.0);
      expect(normalizeVolume(double.nan), 100.0);
      expect(normalizeVolume(double.infinity), 100.0);
      expect(normalizeVolume(-20), 0.0);
      expect(normalizeVolume(180), 100.0);
      expect(normalizeVolume(37.5), 37.5);
    });

    test('调整后的音量写盘并能在新实例读回', () async {
      await file.writeAsString(jsonEncode({'deviceId': 'dev-1', 'deviceName': 'n'}));
      final store = await AppStore.loadFromFile(file);
      store.recordVolume(42);
      await store.save();
      expect(store.volume, 42.0);

      final reloaded = await AppStore.loadFromFile(file);
      expect(reloaded.volume, 42.0);

      final raw = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      expect(raw['volume'], 42.0);
      expect(raw['deviceId'], 'dev-1', reason: '写音量不能丢掉其它配置');
    });

    test('recordVolume 只改内存、不写盘，越界会被钳住', () async {
      await file.writeAsString(jsonEncode({'deviceId': 'dev-1', 'volume': 55}));
      final store = await AppStore.loadFromFile(file);
      final before = await file.readAsString();

      store.recordVolume(35);
      expect(store.volume, 35.0);
      expect(await file.readAsString(), before, reason: '防抖落盘之前不该写文件');

      store.recordVolume(300);
      expect(store.volume, 100.0);
      store.recordVolume(-5);
      expect(store.volume, 0.0);
    });

    test('连续多次 save 会排队写完，最终文件是最后一次的值', () async {
      await file.writeAsString(jsonEncode({'deviceId': 'dev-1', 'volume': 100}));
      final store = await AppStore.loadFromFile(file);
      // 模拟拖动滑条时的密集保存：不等前一次写完就连续触发。
      store.recordVolume(80);
      final first = store.save();
      store.recordVolume(62);
      final second = store.save();
      store.recordVolume(45);
      final third = store.save();
      await Future.wait([first, second, third]);

      final raw = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      expect(raw['volume'], 45.0);
      expect(File('${file.path}.tmp').existsSync(), isFalse);

      final reloaded = await AppStore.loadFromFile(file);
      expect(reloaded.volume, 45.0);
    });
  });

  // 音量平衡是内容层的动态范围处理，不是把用户音量改大或改小。这里锁住
  // 滤镜链的意图：开启时写入带压缩与限幅的 lavfi 图，关闭时不安装；并确认
  // 这个本机开关在旧配置里默认开启、能写盘读回，且不影响同文件里的音量。
  group('音量平衡', () {
    late Directory tmp;
    late File file;

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('pavl_balance_test_');
      file = File('${tmp.path}${Platform.pathSeparator}client.json');
    });

    tearDown(() async {
      if (await tmp.exists()) await tmp.delete(recursive: true);
    });

    test('开启时使用压缩加限幅的滤镜链，关闭时不装滤镜', () {
      final af = audioBalanceFilter(true);
      expect(af, isNotNull);
      expect(af, startsWith('lavfi=['));
      expect(af, endsWith(']'));
      expect(af, contains('acompressor'));
      expect(af, contains('alimiter'));
      expect(af, contains('makeup=8'));
      expect(af, contains('level=false'));
      expect(audioBalanceGraph, isNot(contains('dynaudnorm')));
      expect(audioBalanceGraph, isNot(contains('loudnorm')));
      expect(audioBalanceFilter(false), isNull);
    });

    test('旧配置没有 audioBalance 时默认开启', () async {
      await file.writeAsString(
        jsonEncode({'deviceId': 'dev-1', 'volume': 55}),
      );
      final store = await AppStore.loadFromFile(file);
      expect(store.audioBalance, isTrue);
      expect(store.volume, 55.0, reason: '旧配置的音量不能被重置');
    });

    test('关闭后写盘并在新实例读回，音量保持原值', () async {
      await file.writeAsString(
        jsonEncode({'deviceId': 'dev-1', 'volume': 42}),
      );
      final store = await AppStore.loadFromFile(file);
      store.audioBalance = false;
      await store.save();

      final raw = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      expect(raw['audioBalance'], isFalse);
      expect(raw['volume'], 42.0);

      final reloaded = await AppStore.loadFromFile(file);
      expect(reloaded.audioBalance, isFalse);
      expect(reloaded.volume, 42.0);
    });
  });

  // 控制条按钮的 tooltip 会带上快捷键。Mac 笔记本与紧凑型键盘没有独立的
  // PageUp / PageDown 键，对应操作是 Fn+↑ / Fn+↓，提示不能照搬 PC 键名；
  // Windows 上则保持常见的 PageUp / PageDown。
  group('切换视频的快捷键提示', () {
    test('macOS 显示 Fn+↑ / Fn+↓，不出现 PageUp / PageDown', () {
      expect(previousVideoShortcutHint(TargetPlatform.macOS), 'Fn+↑');
      expect(nextVideoShortcutHint(TargetPlatform.macOS), 'Fn+↓');
    });

    test('Windows 与 Linux 仍显示 PageUp / PageDown', () {
      for (final platform in [
        TargetPlatform.windows,
        TargetPlatform.linux,
      ]) {
        expect(previousVideoShortcutHint(platform), 'PageUp');
        expect(nextVideoShortcutHint(platform), 'PageDown');
      }
    });
  });
}
