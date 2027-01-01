/// 本地文件/文件夹播放的目标解析与同目录播放列表。
library;

import 'dart:io';

import 'folder_playlist.dart';
import 'stream_url.dart' show localVideoExtensions;

/// 取路径里的文件名（同时兼容 / 与 \）。
String localFileName(String path) {
  final slash = path.lastIndexOf('/');
  final backslash = path.lastIndexOf('\\');
  final cut = slash > backslash ? slash : backslash;
  return cut < 0 ? path : path.substring(cut + 1);
}

/// 是否是可作为视频放进本地文件夹播放列表的扩展名。
bool isLocalVideoFile(String path) {
  final dot = path.lastIndexOf('.');
  if (dot < 0 || dot == path.length - 1) return false;
  return localVideoExtensions.contains(path.substring(dot + 1).toLowerCase());
}

/// 列出一个本地文件夹（不递归）里的视频文件，按文件名不区分大小写排序。
List<File> localVideosInDirectory(String directoryPath) {
  final List<FileSystemEntity> children;
  try {
    children = Directory(directoryPath).listSync(followLinks: true);
  } catch (_) {
    return const [];
  }
  final files = <File>[];
  for (final entity in children) {
    if (entity is! File) continue;
    if (!isLocalVideoFile(entity.path)) continue;
    files.add(entity);
  }
  files.sort((a, b) {
    final x = localFileName(a.path).toLowerCase();
    final y = localFileName(b.path).toLowerCase();
    final byName = x.compareTo(y);
    return byName != 0 ? byName : a.path.compareTo(b.path);
  });
  return files;
}

/// 本地路径解析结果：要么得到可播放的视频文件，要么得到错误文案。
class LocalPlayTarget {
  const LocalPlayTarget._({this.filePath, this.error});

  const LocalPlayTarget.file(String path) : this._(filePath: path);
  const LocalPlayTarget.error(String message) : this._(error: message);

  /// 要交给播放器的本地视频文件路径。
  final String? filePath;
  final String? error;

  bool get isValid => filePath != null;
}

/// 把用户填写的本地路径解析成实际要播放的视频文件：
///   - 文件：直接播放该文件；
///   - 文件夹：取按文件名排序后的第一个视频。
LocalPlayTarget resolveLocalPlayTarget(String path) {
  final type = FileSystemEntity.typeSync(path);
  if (type == FileSystemEntityType.notFound) {
    return LocalPlayTarget.error('找不到这个文件或文件夹：$path');
  }
  if (type == FileSystemEntityType.directory) {
    final videos = localVideosInDirectory(path);
    if (videos.isEmpty) {
      return const LocalPlayTarget.error('这个文件夹里没有可播放的视频文件');
    }
    return LocalPlayTarget.file(videos.first.path);
  }
  if (type == FileSystemEntityType.file) {
    return LocalPlayTarget.file(path);
  }
  return LocalPlayTarget.error('无法读取这个路径：$path');
}

/// 为当前播放的本地文件构建同目录播放列表（供上一个/下一个与播完连播）。
FolderPlaylist buildLocalPlaylist(String currentPath) {
  final directory = File(currentPath).parent.path;
  final files = localVideosInDirectory(directory);
  final paths = <String>[];
  final names = <String, String>{};
  for (final file in files) {
    paths.add(file.path);
    names[file.path] = localFileName(file.path);
  }
  var index = paths.indexOf(currentPath);
  if (index < 0 && Platform.isWindows) {
    final lower = currentPath.toLowerCase();
    for (var i = 0; i < paths.length; i++) {
      if (paths[i].toLowerCase() == lower) {
        index = i;
        break;
      }
    }
  }
  if (index < 0) {
    return FolderPlaylist.single(currentPath, name: localFileName(currentPath));
  }
  return FolderPlaylist(paths: paths, index: index, names: names);
}
