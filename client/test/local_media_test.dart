/// 本地文件/文件夹播放：目标解析与同目录播放列表。
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pavl_client/player/local_media.dart';
import 'package:pavl_client/store/app_store.dart';

void main() {
  late Directory tmp;
  String p(String name) => '${tmp.path}${Platform.pathSeparator}$name';

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('pavl_local_media_test_');
    await File(p('b.MP4')).writeAsString('b');
    await File(p('a.mkv')).writeAsString('a');
    await File(p('c.avi')).writeAsString('c');
    await File(p('note.txt')).writeAsString('n');
    final sub = Directory(p('sub'))..createSync();
    await File('${sub.path}${Platform.pathSeparator}0.mp4').writeAsString('0');
  });

  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  test('文件夹解析为按文件名排序后的第一个视频（不递归子目录）', () {
    final target = resolveLocalPlayTarget(tmp.path);
    expect(target.isValid, isTrue);
    expect(localFileName(target.filePath!), 'a.mkv');
  });

  test('单个文件直接播放，缺失路径返回错误', () {
    final f = File(p('c.avi'));
    expect(resolveLocalPlayTarget(f.path).filePath, f.path);
    final missing = resolveLocalPlayTarget(p('missing.mp4'));
    expect(missing.isValid, isFalse);
    expect(missing.error, contains('找不到'));
  });

  test('没有视频的文件夹返回错误', () async {
    final empty = Directory(p('empty'))..createSync();
    await File('${empty.path}${Platform.pathSeparator}a.txt').writeAsString('x');
    final t = resolveLocalPlayTarget(empty.path);
    expect(t.isValid, isFalse);
    expect(t.error, contains('没有可播放的视频'));
  });

  test('同目录播放列表只收视频、按名排序，并定位当前项', () {
    final playlist = buildLocalPlaylist(p('c.avi'));
    expect(playlist.paths.map(localFileName).toList(), ['a.mkv', 'b.MP4', 'c.avi']);
    expect(playlist.index, 2);
    expect(playlist.hasNext, isFalse);
    expect(localFileName(playlist.previousPath!), 'b.MP4');
  });

  test('非视频扩展名的当前文件退化为单条列表', () {
    final playlist = buildLocalPlaylist(p('note.txt'));
    expect(playlist.length, 1);
    expect(playlist.index, 0);
  });

  test('StreamSource.fromJson 对本地路径推导标题', () {
    final s = StreamSource.fromJson({'id': 'x', 'url': 'D:\\workspace\\PAVL'});
    expect(s.title, 'PAVL');
  });
}
