/// 同目录播放列表：供播放页的「上一个 / 下一个」与播完自动连播使用。
///
/// 顺序直接取服务端列目录给的顺序，客户端不再重排，与浏览页里看到的文件
/// 顺序保持一致。
library;

import '../api/pavl_client.dart';

/// 一个文件夹里的视频列表，以及当前播放项在其中的位置。
class FolderPlaylist {
  FolderPlaylist({
    required this.paths,
    required this.index,
    this.names = const {},
  });

  /// 退化列表：只有当前这一个视频（列目录失败，或当前项不在视频列表里）。
  factory FolderPlaylist.single(String path, {String? name}) => FolderPlaylist(
        paths: [path],
        index: 0,
        names: {if (name != null && name.isNotEmpty) path: name},
      );

  /// 从服务端列目录的结果里挑出视频文件，并定位 [currentPath]。
  ///
  /// 只收 `kind == 'video'` 的文件：目录、音频与其它类型不进播放列表。
  /// [index] 为 -1 表示当前项不在视频列表里，此时没有上一个/下一个。
  factory FolderPlaylist.fromBrowse(
    List<BrowseEntry> entries,
    String currentPath,
  ) {
    final paths = <String>[];
    final names = <String, String>{};
    for (final entry in entries) {
      if (entry.isDir || entry.kind != 'video') continue;
      if (entry.path.isEmpty) continue;
      paths.add(entry.path);
      names[entry.path] = entry.name;
    }
    return FolderPlaylist(
      paths: paths,
      index: paths.indexOf(currentPath),
      names: names,
    );
  }

  /// 视频路径，按服务端的顺序。
  final List<String> paths;

  /// 当前播放项在 [paths] 里的下标；不在列表里时为 -1。
  final int index;

  /// 路径到原始文件名的映射，播放页在详情加载出来前拿它当标题。
  final Map<String, String> names;

  /// 列表里的视频总数。
  int get length => paths.length;

  bool get hasPrevious => index > 0;
  bool get hasNext => index >= 0 && index + 1 < paths.length;

  String? get previousPath => hasPrevious ? paths[index - 1] : null;
  String? get nextPath => hasNext ? paths[index + 1] : null;

  String? nameOf(String path) => names[path];

  /// 把当前位置移到 [path]；[path] 不在列表里或位置没变时返回自身。
  FolderPlaylist withCurrent(String path) {
    final next = paths.indexOf(path);
    if (next < 0 || next == index) return this;
    return FolderPlaylist(paths: paths, index: next, names: names);
  }
}

/// 路径所在目录的相对路径；没有目录部分时返回空串。
String parentFolderOf(String path) {
  final slash = path.lastIndexOf('/');
  return slash < 0 ? '' : path.substring(0, slash);
}

/// 取路径里的文件名部分。
String fileNameOf(String path) {
  final slash = path.lastIndexOf('/');
  return slash < 0 ? path : path.substring(slash + 1);
}
