/// 首页聚合与播放源持久化的单元测试。
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pavl_client/api/pavl_client.dart';
import 'package:pavl_client/store/app_store.dart';
import 'package:pavl_client/ui/home_feed.dart';
import 'package:pavl_client/ui/widgets/entry_tile.dart';

ServerConnection server(String id, String name) => ServerConnection(
      serverId: id,
      name: name,
      host: '192.0.2.${id.codeUnitAt(0)}',
      port: 8765,
      token: 'token-$id',
    );

BrowseEntry dir(String name, int children) => BrowseEntry(
      name: name,
      path: name,
      isDir: true,
      children: children,
    );

BrowseEntry video(String name, {List<BrowseSubtitle> subtitles = const []}) =>
    BrowseEntry(
      name: name,
      path: name,
      isDir: false,
      kind: 'video',
      size: 1024 * 1024 * 1024,
      subtitles: subtitles,
    );

void main() {
  group('首页聚合排序', () {
    final a = server('a', '客厅');
    final b = server('b', '卧室');
    final c = server('c', '书房');
    final d = server('d', '老家');
    final entries = <String, List<BrowseEntry>>{
      'a': [dir('电影A', 3), video('A.mp4')],
      'b': [dir('电影B', 4), video('B.mp4')],
      'c': [dir('图书', 2), video('老家.mp4')],
      'd': [dir('老电影', 1)],
    };
    final streams = [
      StreamSource(
        id: 's1',
        title: '直播',
        url: 'https://example.com/live.m3u8',
        lastOpenedAt: 200,
      ),
      StreamSource(
        id: 's2',
        title: '点播',
        url: 'https://example.com/vod.mp4',
        lastOpenedAt: 400,
      ),
    ];

    final feed = buildHomeFeed(
      servers: [a, b, c, d],
      entriesByServer: entries,
      onlineServerIds: {'a', 'b'},
      serverOpenedAt: {'a': 100, 'b': 300, 'c': 500, 'd': 50},
      streams: streams,
    );

    test('在线内容按最近打开排服务器，文件夹在前；播放连接与离线内容顺次排后', () {
      expect(
        feed.onlineEntries.map((e) => e.entry.name).toList(),
        ['电影B', '电影A', 'B.mp4', 'A.mp4'],
      );
      expect(
        feed.streams.map((e) => e.id).toList(),
        ['s2', 's1'],
        reason: '播放连接按最近打开时间倒序',
      );
      expect(
        feed.offlineEntries.map((e) => e.entry.name).toList(),
        ['图书', '老电影', '老家.mp4'],
        reason: '离线服务器按最近打开倒序，文件夹在所有离线视频之前',
      );
      // 离线条目仍带着所属服务器，界面上用它显示来源与重连目标。
      expect(feed.offlineEntries.first.connection.name, '书房');
      expect(feed.offlineEntries.last.connection.name, '书房');
      expect(feed.offlineEntries[1].connection.name, '老家');
      expect(feed.onlineEntries.first.connection.name, '卧室');
    });

    test('没有打开记录时保持原有顺序，播放连接同时间也保持添加顺序', () {
      final same = buildHomeFeed(
        servers: [a, b],
        entriesByServer: {'a': [dir('甲', 1)], 'b': [dir('乙', 1)]},
        onlineServerIds: {'a', 'b'},
        serverOpenedAt: const {},
        streams: [
          StreamSource(id: 's1', title: '一', url: 'https://a/1', lastOpenedAt: 0),
          StreamSource(id: 's2', title: '二', url: 'https://a/2', lastOpenedAt: 0),
        ],
      );
      expect(same.onlineEntries.map((e) => e.entry.name).toList(), ['甲', '乙']);
      expect(same.streams.map((e) => e.id).toList(), ['s1', 's2']);
      expect(same.offlineEntries, isEmpty);
    });

    test('没有共享内容的离线服务器不产生条目', () {
      final feed = buildHomeFeed(
        servers: [c],
        entriesByServer: const {},
        onlineServerIds: const {},
        serverOpenedAt: const {},
        streams: const [],
      );
      expect(feed.onlineEntries, isEmpty);
      expect(feed.offlineEntries, isEmpty);
      expect(feed.streams, isEmpty);
    });
  });

  group('播放源持久化', () {
    late Directory tmp;
    late File file;

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('pavl_sources_test_');
      file = File('${tmp.path}${Platform.pathSeparator}client.json');
    });

    tearDown(() async {
      if (await tmp.exists()) await tmp.delete(recursive: true);
    });

    test('播放连接、最近打开时间与服务器缓存写盘后可读回', () async {
      await file.writeAsString(
        jsonEncode({'deviceId': 'dev-1', 'deviceName': 'n'}),
      );
      final store = await AppStore.loadFromFile(file);
      final stream = await store.addStream(
        title: '示例直播频道',
        url: 'https://example.com/live/stream.m3u8',
      );
      expect(stream.id, isNotEmpty);
      expect(stream.lastOpenedAt, 0);
      await store.touchStream(stream.id);
      expect(stream.lastOpenedAt, greaterThan(0));

      final entries = [
        dir('图书', 2),
        video('示例电影.mp4', subtitles: [
          BrowseSubtitle(name: '示例电影.srt', path: '示例电影.srt', size: 12),
        ]),
      ];
      await store.rememberServerEntries('srv-1', entries);
      await store.touchServer('srv-1');
      await store.upsertServer(server('srv-1', '书房'));

      final reloaded = await AppStore.loadFromFile(file);
      expect(reloaded.streams, hasLength(1));
      expect(reloaded.streams.single.title, '示例直播频道');
      expect(reloaded.streams.single.url, 'https://example.com/live/stream.m3u8');
      expect(reloaded.streams.single.lastOpenedAt, greaterThan(0));
      expect(reloaded.serverOpenedAt['srv-1'], greaterThan(0));
      final cached = reloaded.serverEntries['srv-1']!;
      expect(cached, hasLength(2));
      expect(cached.first.isDir, isTrue);
      expect(cached.first.children, 2);
      expect(cached.last.kind, 'video');
      expect(cached.last.subtitles.single.name, '示例电影.srt');
      expect(cached.last.subtitles.single.matched, isTrue);
    });

    test('同名视频带未匹配字幕时 unmatched 标记也会保留', () async {
      await file.writeAsString(jsonEncode({'deviceId': 'dev-1'}));
      final store = await AppStore.loadFromFile(file);
      await store.rememberServerEntries('srv-1', [
        video('a.mp4', subtitles: [
          BrowseSubtitle(
            name: 'b.srt',
            path: 'b.srt',
            size: 8,
            matched: false,
          ),
        ]),
      ]);
      final reloaded = await AppStore.loadFromFile(file);
      expect(reloaded.serverEntries['srv-1']!.single.subtitles.single.matched,
          isFalse);
    });

    test('删除服务器会清掉它的缓存与最近打开时间，但不影响其它源', () async {
      await file.writeAsString(jsonEncode({'deviceId': 'dev-1'}));
      final store = await AppStore.loadFromFile(file);
      await store.upsertServer(server('srv-1', '书房'));
      await store.upsertServer(server('srv-2', '客厅'));
      await store.rememberServerEntries('srv-1', [dir('图书', 1)]);
      await store.rememberServerEntries('srv-2', [dir('电影', 1)]);
      await store.touchServer('srv-1');
      await store.touchServer('srv-2');

      await store.removeServer('srv-1');
      expect(store.serverById('srv-1'), isNull);
      expect(store.serverOpenedAt.containsKey('srv-1'), isFalse);
      expect(store.serverEntries.containsKey('srv-1'), isFalse);
      expect(store.serverById('srv-2'), isNotNull);
      expect(store.serverEntries['srv-2'], hasLength(1));

      final reloaded = await AppStore.loadFromFile(file);
      expect(reloaded.serverById('srv-1'), isNull);
      expect(reloaded.serverEntries.containsKey('srv-1'), isFalse);
      expect(reloaded.serverEntries['srv-2']!.single.name, '电影');
    });

    test('删除播放连接只删那一条', () async {
      await file.writeAsString(jsonEncode({'deviceId': 'dev-1'}));
      final store = await AppStore.loadFromFile(file);
      final one = await store.addStream(title: '一', url: 'https://a/1.m3u8');
      final two = await store.addStream(title: '二', url: 'https://a/2.mp4');
      await store.removeStream(one.id);
      expect(store.streams.map((e) => e.id).toList(), [two.id]);
      final reloaded = await AppStore.loadFromFile(file);
      expect(reloaded.streams.map((e) => e.id).toList(), [two.id]);
    });

    test('损坏的播放连接地址不会让配置读取崩溃', () async {
      await file.writeAsString(jsonEncode({
        'deviceId': 'dev-1',
        'streams': [
          {'id': 's1', 'url': 'not a url'},
          {'id': '', 'url': 'https://a/1'},
        ],
      }));
      final store = await AppStore.loadFromFile(file);
      expect(store.streams, hasLength(1));
      expect(store.streams.single.title, '网络流');
    });
  });

  group('EntryTile 离线条目', () {
    Widget host(Widget child) => MaterialApp(
          home: Scaffold(body: SizedBox(width: 600, child: child)),
        );

    testWidgets('离线条目显示来源小字与离线标记，不显示箭头与条目数', (tester) async {
      await tester.pumpWidget(host(EntryTile(
        entry: dir('图书', 3),
        offlineSource: '书房 NAS',
        onTap: () {},
      )));
      expect(
        find.textContaining('书房 NAS', findRichText: true),
        findsOneWidget,
      );
      expect(find.text('离线'), findsOneWidget);
      expect(find.text('3 项'), findsNothing);
      expect(find.byIcon(Icons.chevron_right), findsNothing);
      expect(find.byIcon(Icons.folder_outlined), findsOneWidget);
    });

    testWidgets('离线条目重连中显示「重连中」', (tester) async {
      await tester.pumpWidget(host(EntryTile(
        entry: video('老家.mp4'),
        offlineSource: '老家媒体库',
        reconnecting: true,
        onTap: () {},
      )));
      expect(find.text('重连中'), findsOneWidget);
      expect(find.text('离线'), findsNothing);
    });

    testWidgets('在线条目仍显示条目数与箭头，不出现来源与离线标记', (tester) async {
      await tester.pumpWidget(host(EntryTile(
        entry: dir('电影', 12),
        onTap: () {},
      )));
      expect(find.text('电影'), findsOneWidget);
      expect(find.text('12 项'), findsOneWidget);
      expect(find.byIcon(Icons.chevron_right), findsOneWidget);
      expect(find.text('离线'), findsNothing);
    });
  });
}
