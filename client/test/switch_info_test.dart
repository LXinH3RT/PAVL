/// PavlSwitchRow 说明图标的回归测试。
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pavl_client/ui/widgets/apple_ui.dart';

void main() {
  testWidgets('infoText 非空时显示带圆圈的？，点击弹出说明', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: PavlSwitchRow(
          title: '示例开关',
          infoText: '这是一段说明文字。',
          value: true,
          onChanged: (_) {},
        ),
      ),
    ));
    await tester.pump();
    expect(find.byIcon(Icons.help_outline), findsOneWidget);

    await tester.tap(find.byIcon(Icons.help_outline));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('这是一段说明文字。'), findsOneWidget);
    expect(find.text('好'), findsOneWidget);
  });

  testWidgets('infoWarn 时显示带圆圈的！', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: PavlSwitchRow(
          title: '示例开关',
          infoText: '注意。',
          infoWarn: true,
          value: false,
          onChanged: null,
        ),
      ),
    ));
    await tester.pump();
    expect(find.byIcon(Icons.error_outline), findsOneWidget);
    expect(find.byIcon(Icons.help_outline), findsNothing);
  });

  testWidgets('infoText 缺省时不显示图标', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: PavlSwitchRow(title: '示例开关', value: false, onChanged: (_) {}),
      ),
    ));
    await tester.pump();
    expect(find.byIcon(Icons.help_outline), findsNothing);
    expect(find.byIcon(Icons.error_outline), findsNothing);
  });
}
