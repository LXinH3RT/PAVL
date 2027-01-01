/// 首页聚合列表的排序逻辑。
///
/// 单独放在这里而不是写进页面里，是为了能用普通单元测试锁住排序规则：
/// 首页把所有源的共享内容平铺成一条列表，顺序错了用户很难描述清楚。
library;

import '../api/pavl_client.dart';
import '../store/app_store.dart';

/// 首页列表里的一条共享内容：属于哪台服务器、具体是哪个条目。
class HomeFeedEntry {
  const HomeFeedEntry({required this.connection, required this.entry});

  final ServerConnection connection;
  final BrowseEntry entry;
}

/// 首页最终展示的内容。
class HomeFeed {
  const HomeFeed({
    required this.onlineEntries,
    required this.streams,
    required this.offlineEntries,
  });

  /// 在线服务器共享的内容：文件夹在前、其余在后。
  final List<HomeFeedEntry> onlineEntries;

  /// 播放连接，按最近打开时间倒序。
  final List<StreamSource> streams;

  /// 离线服务器缓存的共享内容：文件夹在前、其余在后。
  final List<HomeFeedEntry> offlineEntries;
}

/// 把所有服务器根目录的共享内容合并成一条列表。
///
/// 顺序（不按来源分组，也不显示来源标题）：
///   1. 在线服务器的文件夹，再是其它条目；服务器之间按最近打开时间倒序；
///   2. 播放连接，按最近打开时间倒序；
///   3. 离线服务器的缓存文件夹，再是缓存其它条目；服务器之间按最近打开时间倒序。
///
/// 组内保持服务端给出的顺序；排序函数在时间相同的情况下按原下标兜底，
/// 因为 Dart 的 `List.sort` 不保证稳定。
HomeFeed buildHomeFeed({
  required List<ServerConnection> servers,
  required Map<String, List<BrowseEntry>> entriesByServer,
  required Set<String> onlineServerIds,
  required Map<String, int> serverOpenedAt,
  required List<StreamSource> streams,
}) {
  int opened(ServerConnection server) =>
      serverOpenedAt[server.serverId] ?? 0;

  List<ServerConnection> sortedServers(Iterable<ServerConnection> input) {
    final list = [...input];
    final order = {
      for (var i = 0; i < list.length; i++) list[i].serverId: i,
    };
    list.sort((a, b) {
      final byTime = opened(b).compareTo(opened(a));
      if (byTime != 0) return byTime;
      return order[a.serverId]!.compareTo(order[b.serverId]!);
    });
    return list;
  }

  final online =
      sortedServers(servers.where((s) => onlineServerIds.contains(s.serverId)));
  final offline =
      sortedServers(servers.where((s) => !onlineServerIds.contains(s.serverId)));

  List<HomeFeedEntry> collect(
    List<ServerConnection> list, {
    required bool dirs,
  }) {
    final result = <HomeFeedEntry>[];
    for (final server in list) {
      final entries = entriesByServer[server.serverId] ?? const <BrowseEntry>[];
      for (final entry in entries) {
        if (entry.isDir == dirs) {
          result.add(HomeFeedEntry(connection: server, entry: entry));
        }
      }
    }
    return result;
  }

  final sortedStreams = [...streams];
  final streamOrder = {
    for (var i = 0; i < sortedStreams.length; i++) sortedStreams[i].id: i,
  };
  sortedStreams.sort((a, b) {
    final byTime = b.lastOpenedAt.compareTo(a.lastOpenedAt);
    if (byTime != 0) return byTime;
    return streamOrder[a.id]!.compareTo(streamOrder[b.id]!);
  });

  return HomeFeed(
    onlineEntries: [
      ...collect(online, dirs: true),
      ...collect(online, dirs: false),
    ],
    streams: sortedStreams,
    offlineEntries: [
      ...collect(offline, dirs: true),
      ...collect(offline, dirs: false),
    ],
  );
}
