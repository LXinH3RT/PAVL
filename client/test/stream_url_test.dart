import 'package:flutter_test/flutter_test.dart';
import 'package:pavl_client/player/stream_url.dart';

void main() {
  group('网络流地址校验', () {
    test('接受 HTTP(S)、RTMP(S)、RTSP(S) 并去掉首尾空白', () {
      for (final input in [
        'https://example.com/live/master.m3u8?token=abc',
        'http://127.0.0.1:8080/video.mp4',
        'rtmp://live.example.com/app/streamkey',
        'rtmps://live.example.com/app/streamkey',
        'rtsp://camera.example.com:554/stream1',
        'rtsps://camera.example.com:322/stream1',
        '  https://example.com/a.mp4  ',
      ]) {
        final result = parseStreamUrl(input);
        expect(result.isValid, isTrue, reason: input);
        expect(result.error, isNull);
      }
      expect(
        parseStreamUrl('  https://example.com/a.mp4  ').uri.toString(),
        'https://example.com/a.mp4',
      );
    });

    test('未写协议时不擅自补全，给出明确提示', () {
      for (final input in ['example.com/live.m3u8', '127.0.0.1:8080/a.mp4', '//example.com/a']) {
        final result = parseStreamUrl(input);
        expect(result.isValid, isFalse, reason: input);
        expect(result.error, contains('开头'));
      }
    });

    test('拒绝其它未支持协议（file:// 已按本地路径支持，见下组）', () {
      for (final input in [
        'ftp://example.com/a.mp4',
        'javascript:alert(1)',
        'smb://server/share/a.mp4',
        'gopher://example.com/x',
      ]) {
        final result = parseStreamUrl(input);
        expect(result.isValid, isFalse, reason: input);
        expect(result.error, contains('仅支持'));
      }
    });

    test('空地址、空白字符、缺少主机名都拒绝', () {
      expect(parseStreamUrl('').isValid, isFalse);
      expect(parseStreamUrl('   ').error, contains('请输入'));
      expect(parseStreamUrl('https://example.com/a b.m3u8').error, contains('空格'));
      expect(parseStreamUrl('https://example.com/\n').isValid, isTrue);
      expect(parseStreamUrl('https://').error, contains('主机名'));
      expect(parseStreamUrl('rtmp://').error, contains('主机名'));
    });
  });

  group('本地路径', () {
    test('接受 Windows 盘符路径、UNC、POSIX 绝对路径与带空格的路径', () {
      final win = parseStreamUrl('D:\\workspace\\PAVL');
      expect(win.isValid, isTrue);
      expect(win.isLocal, isTrue);
      expect(win.localPath, 'D:\\workspace\\PAVL');
      expect(win.value, 'D:\\workspace\\PAVL');
      expect(win.uri!.scheme, 'file');

      final forward = parseStreamUrl('D:/videos/示例 电影.mp4');
      expect(forward.isLocal, isTrue);
      expect(forward.localPath, 'D:/videos/示例 电影.mp4');

      final unc = parseStreamUrl('\\\\server\\share\\movie.mkv');
      expect(unc.isLocal, isTrue);

      final posix = parseStreamUrl('/home/me/videos/a.mp4');
      expect(posix.isLocal, isTrue);
      expect(posix.uri!.scheme, 'file');
    });

    test('去掉首尾空白与成对引号（资源管理器复制文件地址）', () {
      final r = parseStreamUrl('  "D:\\workspace\\PAVL"  ');
      expect(r.isLocal, isTrue);
      expect(r.localPath, 'D:\\workspace\\PAVL');
    });

    test('file:// URI 解析成本地路径', () {
      final r = parseStreamUrl('file:///D:/workspace/PAVL');
      expect(r.isLocal, isTrue);
      expect(r.localPath, 'D:\\workspace\\PAVL');
    });

    test('本地路径标题取最后一段', () {
      expect(streamTitleFromValue('D:\\workspace\\PAVL'), 'PAVL');
      expect(streamTitleFromValue('D:\\videos\\示例 电影.mp4'), '示例 电影.mp4');
      expect(streamTitleFromValue('/home/me/videos/'), 'videos');
      expect(streamTitleFromValue('D:\\workspace\\PAVL\\'), 'PAVL');
    });

    test('本地路径不允许换行', () {
      expect(parseStreamUrl('D:\\videos\\a\nb.mp4').isValid, isFalse);
    });

    test('规范化值用于去重：URL 与本地路径各按自身形式', () {
      expect(
        canonicalStreamTarget('  https://example.com/a.mp4 '),
        'https://example.com/a.mp4',
      );
      expect(
        canonicalStreamTarget(' D:\\workspace\\PAVL '),
        'D:\\workspace\\PAVL',
      );
    });
  });

  group('网络流标题', () {
    test('取路径最后一段，不包含查询参数', () {
      final uri = Uri.parse('https://example.com/live/master.m3u8?token=secret');
      expect(streamTitleFromUrl(uri), 'master.m3u8');
      expect(streamTitleFromUrl(uri), isNot(contains('secret')));
    });

    test('路径以斜杠结尾或没有路径时退回主机名', () {
      expect(streamTitleFromUrl(Uri.parse('https://example.com/')), 'example.com');
      expect(streamTitleFromUrl(Uri.parse('https://example.com')), 'example.com');
      expect(
        streamTitleFromUrl(Uri.parse('rtsp://camera.local:554/live/ch1')),
        'ch1',
      );
    });

    test('括号等字符按解码后的文字显示', () {
      expect(
        streamTitleFromUrl(
          Uri.parse('https://example.com/%E7%9B%B4%E6%92%AD/%E4%B8%BB%E7%BA%BF%E7%A8%8B.m3u8'),
        ),
        '主线程.m3u8',
      );
    });
  });

  group('网络流日志脱敏', () {
    test('去掉查询参数、片段与凭据，只保留协议、主机、端口和路径', () {
      final uri = Uri.parse(
        'https://user:pass@example.com:8443/live/index.m3u8?token=secret&sig=xyz#frag',
      );
      final safe = redactStreamUrl(uri);
      expect(safe, contains('https://example.com:8443/live/index.m3u8'));
      expect(safe, contains('?***'));
      expect(safe, isNot(contains('secret')));
      expect(safe, isNot(contains('sig=')));
      expect(safe, isNot(contains('user')));
      expect(safe, isNot(contains('pass')));
      expect(safe, isNot(contains('frag')));
    });

    test('没有查询参数时地址保持干净', () {
      final safe = redactStreamUrl(Uri.parse('rtsp://camera.local:554/stream1'));
      expect(safe, 'rtsp://camera.local:554/stream1');
    });

    test('mpv 报错文字里的带签名地址也逐个脱敏', () {
      final safe = redactStreamText(
        'Failed to open https://user:pass@example.com/a.m3u8?token=secret&sig=xyz.',
      );
      expect(safe, contains('Failed to open https://example.com/a.m3u8?***'));
      expect(safe, isNot(contains('secret')));
      expect(safe, isNot(contains('sig=')));
      expect(safe, isNot(contains('user')));
      expect(safe, isNot(contains('pass')));
    });

    test('普通文本不受影响', () {
      expect(redactStreamText('HTTP error 403'), 'HTTP error 403');
    });
  });

  group('播放协议白名单', () {
    test('包含网络流所需的协议，且不放开危险的本地协议', () {
      for (final protocol in [
        'file',
        'http',
        'https',
        'tcp',
        'tls',
        'rtmp',
        'rtsp',
        'rtp',
        'udp',
      ]) {
        expect(playbackProtocolWhitelist, contains(protocol));
      }
      for (final protocol in ['concat', 'lavfi', 'subfile', 'gopher', 'ftp']) {
        expect(playbackProtocolWhitelist, isNot(contains(protocol)));
      }
    });
  });
}
