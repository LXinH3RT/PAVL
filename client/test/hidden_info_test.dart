/// 说明小字隐藏为 ⓘ / ⚠ 的回归测试。
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pavl_client/api/pavl_client.dart';
import 'package:pavl_client/ui/pair_dialog.dart';
import 'package:pavl_client/ui/stream_url_dialog.dart';
import 'package:pavl_client/ui/widgets/apple_ui.dart';
import 'package:pavl_client/ui/widgets/resume_prompt.dart';

void main() {
  testWidgets('小节标题的说明收进 ⓘ，点按弹出', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: PavlSectionHeader(
          '服务器',
          infoText: '地址填服务端的 IP 或主机名。',
        ),
      ),
    ));
    expect(find.text('地址填服务端的 IP 或主机名。'), findsNothing);
    expect(find.byIcon(Icons.help_outline), findsOneWidget);

    await tester.tap(find.byIcon(Icons.help_outline));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('地址填服务端的 IP 或主机名。'), findsOneWidget);
    expect(find.text('好'), findsOneWidget);
  });

  testWidgets('播放地址对话框把协议说明收进 ⓘ', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(body: StreamUrlDialog()),
    ));
    expect(find.textContaining('支持 HTTP(S)'), findsNothing);
    expect(find.byIcon(Icons.help_outline), findsOneWidget);

    await tester.tap(find.byIcon(Icons.help_outline));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.textContaining('支持 HTTP(S)'), findsOneWidget);
  });

  testWidgets('配对对话框不再显示底部说明，改为标题旁 ⓘ', (tester) async {
    final client = PavlClient(
      connection: ServerConnection(
        serverId: 's1',
        name: '测试服务器',
        host: '127.0.0.1',
        port: 8765,
      ),
    );
    addTearDown(client.close);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: PairDialog(
          client: client,
          serverName: '测试服务器',
          deviceId: 'd1',
          deviceName: 'n1',
        ),
      ),
    ));
    await tester.pump();
    expect(find.textContaining('配对成功后'), findsNothing);
    expect(find.byIcon(Icons.help_outline), findsOneWidget);

    await tester.tap(find.byIcon(Icons.help_outline));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.textContaining('配对成功后'), findsOneWidget);
  });

  testWidgets('续播提示把来源说明收进 ⓘ', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ResumePromptDialog(
          record: ProgressRecord(position: 60, duration: 600),
          title: '示例影片',
          crossDevice: false,
        ),
      ),
    ));
    expect(find.text('这是本机上次的播放位置。'), findsNothing);
    expect(find.byIcon(Icons.help_outline), findsOneWidget);

    await tester.tap(find.byIcon(Icons.help_outline));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('这是本机上次的播放位置。'), findsOneWidget);
  });
}