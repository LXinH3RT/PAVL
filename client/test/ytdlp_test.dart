/// yt-dlp 解析与 Cookie 管理的回归测试。
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pavl_client/player/ytdlp.dart';
import 'package:pavl_client/store/app_store.dart';
import 'package:pavl_client/ui/source_settings.dart';

YtDlpProcessResult _ok(String json) => YtDlpProcessResult(0, json, '');
YtDlpProcessResult _err(String stderr) => YtDlpProcessResult(1, '', stderr);

const String _fakeJson =
    '{"title":"示例视频","formats":[{"url":"https://cdn.example.com/v.mp4","vcodec":"avc1","acodec":"mp4a","height":720,"ext":"mp4"}]}';

void main() {
  group('直链判定', () {
    test('已知媒体扩展名与 RTMP/RTSP 不交给 yt-dlp', () {
      expect(isDirectMediaUrl('https://example.com/a.mp4?token=1'), isTrue);
      expect(isDirectMediaUrl('https://example.com/live/master.m3u8'), isTrue);
      expect(isDirectMediaUrl('rtmp://example.com/live/stream'), isTrue);
      expect(isDirectMediaUrl('https://example.com/watch?v=1'), isFalse);
      expect(shouldResolveWithYtDlp('https://example.com/watch?v=1'), isTrue);
      expect(shouldResolveWithYtDlp('https://example.com/a.mp4'), isFalse);
      expect(shouldResolveWithYtDlp('D:\\videos\\a.mp4'), isFalse);
    });
  });

  group('Cookie 格式', () {
    test('Netscape 格式保留 #HttpOnly_ 行', () {
      final result = normalizeCookieText(
        '# Netscape HTTP Cookie File\n'
        '#HttpOnly_.bilibili.com\tTRUE\t/\tTRUE\t0\tSESSDATA\tabc\n'
        '.bilibili.com\tTRUE\t/\tFALSE\t0\tbili_jct\tdef\n',
      );
      expect(result.isValid, isTrue);
      expect(result.content, contains('#HttpOnly_.bilibili.com\tTRUE'));
      expect(result.content, contains('.bilibili.com\tTRUE\t/\tFALSE\t0\tbili_jct'));
    });

    test('Cookie 请求头需要域名并转换成 Netscape 行', () {
      final result = normalizeCookieText('SESSDATA=abc; bili_jct=def', domain: 'bilibili.com');
      expect(result.isValid, isTrue);
      expect(result.content, contains('.bilibili.com\tTRUE\t/\tTRUE\t0\tSESSDATA\tabc'));
      expect(result.content, contains('.bilibili.com\tTRUE\t/\tTRUE\t0\tbili_jct\tdef'));
      final missingDomain = normalizeCookieText('SESSDATA=abc');
      expect(missingDomain.isValid, isFalse);
      expect(missingDomain.error, contains('域名'));
    });

    test('账号密码或无效内容被拒绝', () {
      final result = normalizeCookieText('user:pass');
      expect(result.isValid, isFalse);
      expect(result.error, isNotNull);
    });
  });

  group('Cookie 状态', () {
    final now = DateTime(2027, 1, 1, 12);
    String line(String expiry, String name) =>
        '.bilibili.com\tTRUE\t/\tTRUE\t$expiry\t$name\tv';

    test('最早过期时间、会话 Cookie 与提示文案', () {
      final future = now.add(const Duration(days: 30)).millisecondsSinceEpoch ~/ 1000;
      final content = [
        '# Netscape HTTP Cookie File',
        line('$future', 'SESSDATA'),
        line('0', 'buvid3'),
      ].join('\n');
      final status = parseCookieStatus(content, now: now);
      expect(status.count, 2);
      expect(status.sessionCount, 1);
      expect(status.expiredCount, 0);
      expect(status.earliestExpiry, DateTime.fromMillisecondsSinceEpoch(future * 1000));
      final text = cookieStatusText(status, now: now);
      expect(text, contains('已启用，最早于'));
      expect(text, contains('部分会话 Cookie（0=会话级）'));
      expect(cookieStatusNeedsAttention(status, now: now), isFalse);
    });

    test('即将过期与已过期提醒', () {
      final soon = now.add(const Duration(days: 3)).millisecondsSinceEpoch ~/ 1000;
      final soonStatus = parseCookieStatus(line('$soon', 'SESSDATA'), now: now);
      expect(cookieStatusNeedsAttention(soonStatus, now: now), isTrue);
      expect(cookieStatusText(soonStatus, now: now), contains('即将过期'));

      final past = now.subtract(const Duration(days: 3)).millisecondsSinceEpoch ~/ 1000;
      final expired = parseCookieStatus(line('$past', 'SESSDATA'), now: now);
      expect(expired.expiredCount, 1);
      expect(cookieStatusText(expired, now: now), contains('已过期'));
      expect(cookieStatusNeedsAttention(expired, now: now), isTrue);
    });

    test('只有会话 Cookie 时的文案', () {
      final status = parseCookieStatus(line('0', 'buvid3'), now: now);
      expect(status.sessionCount, 1);
      expect(status.earliestExpiry, isNull);
      expect(cookieStatusText(status, now: now), '已启用，会话 Cookie（0=会话级）');
      expect(cookieStatusText(const CookieStatus(), now: now), '未导入 Cookie 文件');
    });
  });

  group('yt-dlp 格式选择', () {
    test('分离音视频选择最佳视频与音频并合并请求头', () {
      final info = <String, Object?>{
        'title': '示例视频',
        'is_live': false,
        'http_headers': {'Origin': 'https://site.example'},
        'formats': [
          {'url': 'https://cdn.example.com/v1080.mp4', 'ext': 'mp4', 'vcodec': 'avc1.640028', 'acodec': 'none', 'height': 1080, 'fps': 30, 'tbr': 5000, 'http_headers': {'User-Agent': 'UA', 'Referer': 'https://site.example/'}},
          {'url': 'https://cdn.example.com/v720.mp4', 'ext': 'mp4', 'vcodec': 'avc1.64001f', 'acodec': 'none', 'height': 720, 'fps': 30, 'tbr': 2500},
          {'url': 'https://cdn.example.com/a.m4a', 'ext': 'm4a', 'vcodec': 'none', 'acodec': 'mp4a.40.2', 'abr': 128},
          {'url': 'https://cdn.example.com/a.webm', 'ext': 'webm', 'vcodec': 'none', 'acodec': 'opus', 'abr': 160},
          {'url': 'https://cdn.example.com/sb', 'ext': 'mhtml', 'vcodec': 'none', 'acodec': 'none'},
        ],
      };
      final media = parseYtDlpInfo(info);
      expect(media.url, 'https://cdn.example.com/v1080.mp4');
      expect(media.audioUrl, 'https://cdn.example.com/a.m4a');
      expect(media.title, '示例视频');
      expect(media.headers['User-Agent'], 'UA');
      expect(media.headers['Referer'], 'https://site.example/');
      expect(media.headers['Origin'], 'https://site.example');
      expect(media.isLive, isFalse);
    });

    test('合并流不设置外挂音轨', () {
      final media = parseYtDlpInfo({
        'title': '合并',
        'formats': [
          {'url': 'https://cdn.example.com/mux.mp4', 'ext': 'mp4', 'vcodec': 'avc1', 'acodec': 'mp4a', 'height': 720},
        ],
      });
      expect(media.url, 'https://cdn.example.com/mux.mp4');
      expect(media.audioUrl, isNull);
    });

    test('直播选择最高合并流并标记 isLive', () {
      final media = parseYtDlpInfo({
        'title': '直播',
        'is_live': true,
        'formats': [
          {'url': 'https://cdn.example.com/live.flv', 'ext': 'flv', 'vcodec': 'avc1', 'acodec': 'mp4a', 'height': 720},
          {'url': 'https://cdn.example.com/live480.flv', 'ext': 'flv', 'vcodec': 'avc1', 'acodec': 'mp4a', 'height': 480},
        ],
      });
      expect(media.url, 'https://cdn.example.com/live.flv');
      expect(media.audioUrl, isNull);
      expect(media.isLive, isTrue);
    });

    test('顶层 url 回退与无格式报错', () {
      final media = parseYtDlpInfo({
        'title': '直连',
        'url': 'https://cdn.example.com/only.mp4',
        'vcodec': 'avc1',
        'acodec': 'mp4a',
        'http_headers': {'X-A': '1'},
      });
      expect(media.url, 'https://cdn.example.com/only.mp4');
      expect(media.headers['X-A'], '1');
      expect(() => parseYtDlpInfo({'title': '空', 'formats': []}), throwsA(isA<StreamResolveException>()));
    });
  });

  group('yt-dlp 调用与错误', () {
    test('浏览器登录态参数优先', () async {
      final calls = <List<String>>[];
      final media = await resolveWithYtDlp(
        'https://example.com/watch?v=1',
        executable: '/fake/yt-dlp',
        browser: 'chrome',
        cookiesFile: '/fake/cookies.txt',
        runner: (executable, args) async {
          calls.add(args);
          return _ok(_fakeJson);
        },
      );
      expect(calls.length, 1);
      expect(calls.single, contains('--cookies-from-browser'));
      expect(calls.single, contains('chrome'));
      expect(calls.single, isNot(contains('--cookies')));
      expect(media.title, '示例视频');
    });

    test('浏览器登录态失败时自动回退到 cookies.txt 并给出提示', () async {
      var i = 0;
      final calls = <List<String>>[];
      final media = await resolveWithYtDlp(
        'https://example.com/watch?v=1',
        executable: '/fake/yt-dlp',
        browser: 'chrome',
        cookiesFile: '/fake/cookies.txt',
        runner: (executable, args) async {
          calls.add(args);
          if (i++ == 0) return _err('ERROR: Failed to decrypt with DPAPI');
          return _ok(_fakeJson);
        },
      );
      expect(calls.length, 2);
      expect(calls[0], contains('--cookies-from-browser'));
      expect(calls[1], contains('--cookies'));
      expect(calls[1], contains('/fake/cookies.txt'));
      expect(media.notice, contains('已回退到 cookies.txt'));
    });

    test('托管 Cookie 文件模式传 --cookies', () async {
      final calls = <List<String>>[];
      await resolveWithYtDlp(
        'https://example.com/watch?v=1',
        executable: '/fake/yt-dlp',
        cookiesFile: '/fake/cookies.txt',
        runner: (executable, args) async {
          calls.add(args);
          return _ok(_fakeJson);
        },
      );
      expect(calls.single, contains('--cookies'));
      expect(calls.single, contains('/fake/cookies.txt'));
    });

    test('登录类与不支持类错误给出明确文案', () {
      expect(ytDlpErrorMessage(_err('ERROR: Sign in to confirm your age')), contains('登录状态已失效'));
      expect(ytDlpErrorMessage(_err('ERROR: Unsupported URL: https://x/')), contains('不支持'));
      expect(ytDlpErrorMessage(_err('ERROR: This video is DRM protected')), contains('DRM'));
    });

    test('浏览器失败且没有 cookies.txt 时报错提示原因', () async {
      await expectLater(
        resolveWithYtDlp(
          'https://example.com/watch?v=1',
          executable: '/fake/yt-dlp',
          browser: 'firefox',
          runner: (executable, args) async => _err('ERROR: could not find firefox cookies database'),
        ),
        throwsA(isA<StreamResolveException>().having(
          (error) => error.message,
          'message',
          contains('浏览器登录态读取失败'),
        )),
      );
    });
  });

  test('AppStore 保存 yt-dlp 与 Cookie 设置', () async {
    final dir = await Directory.systemTemp.createTemp('pavl-ytdlp-test');
    addTearDown(() async {
      if (await dir.exists()) await dir.delete(recursive: true);
    });
    final file = File('${dir.path}${Platform.pathSeparator}client.json');
    final store = await AppStore.loadFromFile(file);
    store.ytdlpEnabled = true;
    store.ytdlpPath = '/opt/yt-dlp';
    store.browserCookies = 'firefox';
    await store.save();
    final reloaded = await AppStore.loadFromFile(file);
    expect(reloaded.ytdlpEnabled, isTrue);
    expect(reloaded.ytdlpPath, '/opt/yt-dlp');
    expect(reloaded.browserCookies, 'firefox');
  });

  testWidgets('添加网页视频地址时提醒开启 yt-dlp', (tester) async {
    late final Directory dir;
    late final AppStore store;
    await tester.runAsync(() async {
      dir = await Directory.systemTemp.createTemp('pavl-reminder-test');
      final file = File('${dir.path}${Platform.pathSeparator}client.json');
      store = await AppStore.loadFromFile(file);
    });
    addTearDown(() async {
      if (await dir.exists()) await dir.delete(recursive: true);
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: SourcesSettingsPane(store: store)),
        ),
      ),
    );
    await tester.pump();
    final field = find.byWidgetPredicate(
      (widget) =>
          widget is TextField &&
          (widget.decoration?.hintText ?? '')
              .contains('example.com/live/stream.m3u8'),
    );
    expect(field, findsOneWidget);
    await tester.enterText(field, 'https://www.bilibili.com/video/BV1k12szrExA/');
    await tester.pump();
    await tester.tap(find.text('添加'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('这个地址需要 yt-dlp 解析'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(store.streams, isEmpty);
  });
}
