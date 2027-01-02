/// 设置 → 关于页的多服务器信息展示测试。
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pavl_client/api/pavl_client.dart';
import 'package:pavl_client/app.dart';
import 'package:pavl_client/store/app_store.dart';
import 'package:pavl_client/ui/settings_screen.dart';

void main() {
  testWidgets('关于页只显示已配对服务器：一行紧凑展示，绿/红/灰状态点', (tester) async {
    late Directory dir;
    late AppStore store;
    await tester.runAsync(() async {
      dir = await Directory.systemTemp.createTemp('pavl-about-servers');
      final file = File('${dir.path}${Platform.pathSeparator}client.json');
      store = await AppStore.loadFromFile(file);
    });
    addTearDown(() async {
      if (await dir.exists()) await dir.delete(recursive: true);
    });
    await tester.binding.setSurfaceSize(const Size(1000, 1800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    store.servers = [
      ServerConnection(
        serverId: 's1',
        name: '书房 NAS',
        host: '127.0.0.1',
        port: 18771,
        token: 'token-1',
        storage: 'portable',
      ),
      ServerConnection(
        serverId: 's2',
        name: '客厅主机',
        host: '127.0.0.1',
        port: 18773,
        token: 'old-token',
        storage: 'installed',
      ),
      ServerConnection(
        serverId: 's3',
        name: '老家媒体库',
        host: '192.0.2.20',
        port: 8765,
      ),
      ServerConnection(
        serverId: 's4',
        name: '离线主机',
        host: '192.0.2.21',
        port: 8765,
        token: 'token-4',
        storage: 'portable',
      ),
    ];
    await tester.pumpWidget(MaterialApp(
      home: SettingsScreen(
        store: store,
        initialTab: SettingsTab.about,
        serverProbe: (host, port) async {
          if (host == '127.0.0.1') {
            return DiscoveredServer(
              name: port == 18771 ? '书房 NAS' : '客厅主机',
              host: host,
              port: port,
              version: port == 18771 ? '0.2.8' : '0.2.7',
              serverId: port == 18771 ? 's1' : 's2',
              requiresPairing: true,
              storage: port == 18771 ? 'portable' : 'installed',
            );
          }
          return null;
        },
        authCheck: (server) async => server.serverId != 's2',
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    // 未配对的服务器不显示。
    expect(find.text('老家媒体库'), findsNothing);
    expect(find.text('书房 NAS'), findsOneWidget);
    expect(find.text('客厅主机'), findsOneWidget);
    expect(find.text('离线主机'), findsOneWidget);
    // 紧凑行没有字段标签，也不再有单独的「服务端版本」行。
    expect(find.text('服务端版本'), findsNothing);
    expect(find.text('版本'), findsNothing);
    expect(find.text('地址'), findsNothing);
    // 名称、地址、存储形态、版本直接排在同一行。
    expect(find.text('127.0.0.1:18771'), findsOneWidget);
    expect(find.text('127.0.0.1:18773'), findsOneWidget);
    expect(find.text('192.0.2.21:8765'), findsOneWidget);
    expect(find.text('便携版'), findsNWidgets(2));
    expect(find.text('安装版'), findsOneWidget);
    expect(find.text('0.2.8'), findsNWidgets(2)); // 客户端版本 + 书房 NAS。
    expect(find.text('0.2.7'), findsOneWidget);
    // 离线服务器拿不到版本，显示占位符。
    expect(find.text('—'), findsOneWidget);
    // 汇总：已配对 3 台（1 在线 / 1 配对失效 / 1 离线）。
    expect(find.text('已配对 3 台 · 1 台在线 · 1 台配对已失效 · 1 台离线'), findsOneWidget);

    Color dotColor(String id) {
      final container = tester.widget<Container>(find.byKey(ValueKey('server-dot-$id')));
      return (container.decoration! as BoxDecoration).color!;
    }

    expect(dotColor('s1'), PavlColors.success);
    expect(dotColor('s2'), PavlColors.danger);
    expect(dotColor('s4'), PavlColors.tertiary);
    expect(find.byKey(const ValueKey('server-dot-s3')), findsNothing);
  });

  testWidgets('没有已配对服务器时给出提示，不显示未配对服务器', (tester) async {
    late Directory dir;
    late AppStore store;
    await tester.runAsync(() async {
      dir = await Directory.systemTemp.createTemp('pavl-about-empty');
      final file = File('${dir.path}${Platform.pathSeparator}client.json');
      store = await AppStore.loadFromFile(file);
    });
    addTearDown(() async {
      if (await dir.exists()) await dir.delete(recursive: true);
    });
    await tester.binding.setSurfaceSize(const Size(1000, 1800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    store.servers = [
      ServerConnection(
        serverId: 'unpaired',
        name: '未配对服务器',
        host: '192.0.2.30',
        port: 8765,
      ),
    ];
    await tester.pumpWidget(MaterialApp(
      home: SettingsScreen(store: store, initialTab: SettingsTab.about),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('服务端版本'), findsNothing);
    expect(find.text('未配对服务器'), findsNothing);
    expect(find.text('还没有已配对的服务器。在「播放源」里填写 PIN 配对后会显示在这里。'), findsOneWidget);
  });
}