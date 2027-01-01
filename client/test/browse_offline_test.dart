/// 浏览页在服务器断开时的导航回归测试。
///
/// 服务器断开后，浏览页加载失败；此前「上一级/返回」按钮按已成功
/// 加载的路径决定形态，失败时路径不更新，用户会一直停在失败页，
/// 回不到首页。修复后：路径与面包屑在发起加载时就更新，逐级退回
/// 根目录后 AppBar 恢复默认返回按钮，且错误页提供「返回首页」。
///
/// 注意：testWidgets 运行在 FakeAsync 区间，真实文件/网络 I/O 必须
/// 包在 tester.runAsync 里，否则永远等不到完成事件。这里通过
/// BrowseScreen 的 clientFactory 注入一个立即失败的客户端，
/// 测试内完全不做真实网络请求；仅配置文件读写包在 runAsync 里。
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pavl_client/api/pavl_client.dart';
import 'package:pavl_client/store/app_store.dart';
import 'package:pavl_client/ui/browse_screen.dart';

/// 立即失败的客户端：browse 抛 PavlNetworkError，不发任何真实请求。
class _FailingClient extends PavlClient {
  _FailingClient() : super(connection: _stubConnection(), deviceId: 'dev-1');

  static ServerConnection _stubConnection() => ServerConnection(
        serverId: 'stub',
        name: 'stub',
        host: '127.0.0.1',
        port: 1,
      );

  @override
  Future<List<BrowseEntry>> browse(String path) async {
    throw PavlNetworkError('连接被中断');
  }
}

/// 有内容的假客户端：用于验证首页→文件夹→子文件夹→返回的导航路径。
class _FakeClient extends PavlClient {
  _FakeClient() : super(connection: _FailingClient._stubConnection(), deviceId: 'dev-1');

  @override
  Future<List<BrowseEntry>> browse(String path) async {
    if (path == '多媒体文件') {
      return [
        BrowseEntry(
          name: '电视剧',
          path: '多媒体文件/电视剧',
          isDir: true,
          children: 2,
        ),
        BrowseEntry(
          name: '电影',
          path: '多媒体文件/电影',
          isDir: true,
          children: 3,
        ),
      ];
    }
    if (path == '多媒体文件/电视剧') {
      return [
        BrowseEntry(
          name: '第1集.mp4',
          path: '多媒体文件/电视剧/第1集.mp4',
          isDir: false,
          kind: 'video',
          size: 1024,
        ),
      ];
    }
    return const [];
  }
}

Future<AppStore> _makeStore(Directory tmp) async {
  final file = File('${tmp.path}${Platform.pathSeparator}client.json');
  await file.writeAsString(
    jsonEncode({'deviceId': 'dev-1', 'deviceName': '测试设备'}),
  );
  return AppStore.loadFromFile(file);
}

void main() {
  testWidgets('服务器断开时浏览页显示错误并提供「返回首页」', (tester) async {
    Directory? tmp;
    late final AppStore store;
    await tester.runAsync(() async {
      tmp = await Directory.systemTemp.createTemp('pavl_browse_test_');
      store = await _makeStore(tmp!);
    });
    addTearDown(() {
      final dir = tmp;
      if (dir != null) {
        return tester.runAsync(() async {
          if (await dir.exists()) await dir.delete(recursive: true);
        });
      }
    });
    final connection = ServerConnection(
      serverId: 'srv-1',
      name: '书房 NAS',
      host: '127.0.0.1',
      port: 1,
      token: 'token',
    );

    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          key: const ValueKey('open-browse'),
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => BrowseScreen(
                store: store,
                connection: connection,
                initialPath: 'media',
                clientFactory: (_) => _FailingClient(),
              ),
            ),
          ),
          child: const Text('打开浏览页'),
        ),
      ),
    ));

    await tester.tap(find.byKey(const ValueKey('open-browse')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.byType(BrowseScreen), findsOneWidget);
    expect(find.text('无法读取目录'), findsOneWidget);
    expect(find.text('返回首页'), findsOneWidget);
    // 进入层（首页点进来的文件夹）的返回按钮直接回首页，不再显示「上一级」。
    expect(find.byTooltip('返回首页'), findsOneWidget);
    expect(find.byTooltip('上一级'), findsNothing);

    await tester.tap(find.text('返回首页'));
    // 不用 pumpAndSettle：加载动画永不停止会让它等满 10 分钟超时。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    expect(find.byType(BrowseScreen), findsNothing);
    expect(find.text('打开浏览页'), findsOneWidget);
  });

  testWidgets('子文件夹加载失败时显示上一级，退回进入层后恢复返回首页', (tester) async {
    Directory? tmp;
    late final AppStore store;
    await tester.runAsync(() async {
      tmp = await Directory.systemTemp.createTemp('pavl_browse_test_');
      store = await _makeStore(tmp!);
    });
    addTearDown(() {
      final dir = tmp;
      if (dir != null) {
        return tester.runAsync(() async {
          if (await dir.exists()) await dir.delete(recursive: true);
        });
      }
    });
    final connection = ServerConnection(
      serverId: 'srv-1',
      name: '书房 NAS',
      host: '127.0.0.1',
      port: 1,
      token: 'token',
    );

    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          key: const ValueKey('open-browse'),
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => BrowseScreen(
                store: store,
                connection: connection,
                initialPath: 'media',
                clientFactory: (_) => _FailSubfolderClient(),
              ),
            ),
          ),
          child: const Text('首页占位'),
        ),
      ),
    ));

    await tester.tap(find.byKey(const ValueKey('open-browse')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('剧集'), findsOneWidget);
    expect(find.byTooltip('返回首页'), findsOneWidget);

    // 进入子文件夹时连接中断：停在更深一层，返回按钮是「上一级」。
    await tester.tap(find.text('剧集'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('无法读取目录'), findsOneWidget);
    expect(find.byTooltip('上一级'), findsOneWidget);

    // 退回进入层：重新加载 media 成功，返回按钮恢复为「返回首页」。
    await tester.tap(find.byTooltip('上一级'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('剧集'), findsOneWidget);
    expect(find.byTooltip('上一级'), findsNothing);
    expect(find.byTooltip('返回首页'), findsOneWidget);

    // 再点返回直接回首页。
    await tester.tap(find.byTooltip('返回首页'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    expect(find.byType(BrowseScreen), findsNothing);
    expect(find.text('首页占位'), findsOneWidget);
  });

  testWidgets('进入层的返回直接回首页，子文件夹的返回回上一级', (tester) async {
    Directory? tmp;
    late final AppStore store;
    await tester.runAsync(() async {
      tmp = await Directory.systemTemp.createTemp('pavl_browse_test_');
      store = await _makeStore(tmp!);
    });
    addTearDown(() {
      final dir = tmp;
      if (dir != null) {
        return tester.runAsync(() async {
          if (await dir.exists()) await dir.delete(recursive: true);
        });
      }
    });
    final connection = ServerConnection(
      serverId: 'srv-1',
      name: '书房 NAS',
      host: '127.0.0.1',
      port: 1,
      token: 'token',
    );

    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          key: const ValueKey('open-browse'),
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => BrowseScreen(
                store: store,
                connection: connection,
                initialPath: '多媒体文件',
                clientFactory: (_) => _FakeClient(),
              ),
            ),
          ),
          child: const Text('首页占位'),
        ),
      ),
    ));

    // 首页点「多媒体文件」→ 看到子文件夹列表。
    await tester.tap(find.byKey(const ValueKey('open-browse')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('电视剧'), findsOneWidget);
    expect(find.byTooltip('返回首页'), findsOneWidget);
    expect(find.byTooltip('上一级'), findsNothing);

    // 进入子文件夹后，返回按钮变成「上一级」。
    await tester.tap(find.text('电视剧'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('第1集.mp4'), findsOneWidget);
    expect(find.byTooltip('上一级'), findsOneWidget);

    // 上一级回到「多媒体文件」这一层，返回按钮恢复为「返回首页」。
    await tester.tap(find.byTooltip('上一级'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('电视剧'), findsOneWidget);
    expect(find.byTooltip('上一级'), findsNothing);
    expect(find.byTooltip('返回首页'), findsOneWidget);

    // 再点返回直接回到首页（不是浏览页的根目录列表）。
    await tester.tap(find.byTooltip('返回首页'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    expect(find.byType(BrowseScreen), findsNothing);
    expect(find.text('首页占位'), findsOneWidget);
  });
}
/// 进入 media 正常，进入其子文件夹时连接中断的假客户端。
class _FailSubfolderClient extends PavlClient {
  _FailSubfolderClient()
      : super(connection: _FailingClient._stubConnection(), deviceId: 'dev-1');

  @override
  Future<List<BrowseEntry>> browse(String path) async {
    if (path == 'media') {
      return [
        BrowseEntry(name: '剧集', path: 'media/剧集', isDir: true, children: 1),
      ];
    }
    throw PavlNetworkError('连接被中断');
  }
}
