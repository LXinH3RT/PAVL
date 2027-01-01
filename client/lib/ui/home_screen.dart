/// 主页：把所有播放源共享的内容聚合成一条列表。
///
/// 启动后并行探测已保存的服务器：
///   - 在线服务器：拉取根目录并缓存，共享的文件夹/视频直接铺在列表里；
///   - 离线服务器：用上次成功拉到的缓存照常列出，整行变暗并标注来源与
///     「离线」，点击任一条目会尝试重连它所属的服务器；
///   - 播放连接：按最近打开时间与在线内容排在一起，不显示在线状态。
///
/// 列表里不出现源标题，也不按来源分组；排序规则见 [buildHomeFeed]。
/// 添加、删除播放源都在「设置 → 播放源」，首页不再放开输入表单。
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../api/discovery.dart';
import '../api/pavl_client.dart';
import '../app.dart';
import '../store/app_store.dart';
import '../util/app_log.dart';
import 'browse_screen.dart';
import 'home_feed.dart';
import 'player_screen.dart';
import 'settings_screen.dart';
import 'stream_url_dialog.dart';
import 'widgets/apple_ui.dart';
import 'widgets/entry_tile.dart';

/// 主页。
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.store});

  final AppStore store;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  /// 在线服务器 id；不在集合里的按离线展示。
  final Set<String> _online = {};

  /// 各服务器根目录内容：在线的是刚拉到的，离线的是上次缓存。
  final Map<String, List<BrowseEntry>> _entries = {};

  /// 正在重连的服务器 id。
  final Set<String> _reconnecting = {};

  bool _refreshing = false;
  bool _refreshQueued = false;

  @override
  void initState() {
    super.initState();
    // 先把上次的缓存铺出来，离线也能立刻看到内容；探测结果回来后再更新。
    for (final server in widget.store.servers) {
      final cached = widget.store.serverEntries[server.serverId];
      if (cached != null) _entries[server.serverId] = cached;
    }
    unawaited(_refresh());
  }

  /// 探测全部已保存的服务器并刷新各自根目录。
  Future<void> _refresh() async {
    if (_refreshing) {
      _refreshQueued = true;
      return;
    }
    _refreshing = true;
    try {
      do {
        _refreshQueued = false;
        await _refreshOnce();
      } while (_refreshQueued && mounted);
    } finally {
      _refreshing = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> _refreshOnce() async {
    final servers = [...widget.store.servers];
    final aliveIds = {for (final s in servers) s.serverId};
    final results = await Future.wait(servers.map(_probeAndFetch));
    if (!mounted) return;
    setState(() {
      _entries.removeWhere((id, _) => !aliveIds.contains(id));
      _online.clear();
      for (final result in results) {
        if (result.online) _online.add(result.serverId);
        final entries = result.entries;
        if (entries != null) _entries[result.serverId] = entries;
      }
    });
  }

  /// 探活一台服务器；通了就拉根目录并写入缓存，不通就只带 id 返回。
  Future<_ServerResult> _probeAndFetch(ServerConnection saved) async {
    final probed = await probeHost(saved.host, saved.port);
    if (probed == null) return _ServerResult(saved.serverId, online: false);

    var connection = saved;
    if (probed.name != saved.name ||
        probed.host != saved.host ||
        probed.port != saved.port ||
        probed.storage != saved.storage) {
      connection = saved.copyWith(
        name: probed.name,
        host: probed.host,
        port: probed.port,
        storage: probed.storage,
      );
      await widget.store.upsertServer(connection);
    }

    final client = PavlClient(
      connection: connection,
      deviceId: widget.store.deviceId,
    );
    try {
      final entries = _dirsFirst(await client.browse(''));
      await widget.store.rememberServerEntries(saved.serverId, entries);
      logLine('home', '${saved.name} 在线，共享 ${entries.length} 项');
      return _ServerResult(saved.serverId, online: true, entries: entries);
    } on PavlApiError catch (error) {
      logLine('home', '${saved.name} 根目录读取失败（${error.code}），按离线展示');
      return _ServerResult(saved.serverId, online: false);
    } on PavlNetworkError catch (error) {
      logLine('home', '${saved.name} 根目录读取失败（${error.message}），按离线展示');
      return _ServerResult(saved.serverId, online: false);
    } catch (error) {
      logLine('home', '${saved.name} 根目录读取失败（$error），按离线展示');
      return _ServerResult(saved.serverId, online: false);
    } finally {
      client.close();
    }
  }

  /// 文件夹在前、其余在后，组内保持服务端顺序（与服务端排序规则一致）。
  List<BrowseEntry> _dirsFirst(List<BrowseEntry> entries) {
    final dirs = <BrowseEntry>[];
    final others = <BrowseEntry>[];
    for (final entry in entries) {
      (entry.isDir ? dirs : others).add(entry);
    }
    return [...dirs, ...others];
  }

  /// 点击离线条目：重连它所属的服务器。
  Future<void> _reconnect(ServerConnection server) async {
    if (_reconnecting.contains(server.serverId)) return;
    setState(() => _reconnecting.add(server.serverId));
    final current = widget.store.serverById(server.serverId) ?? server;
    final result = await _probeAndFetch(current);
    if (!mounted) return;
    setState(() {
      _reconnecting.remove(server.serverId);
      if (result.online) {
        _online.add(server.serverId);
        final entries = result.entries;
        if (entries != null) _entries[server.serverId] = entries;
      } else {
        _online.remove(server.serverId);
      }
    });
    if (result.online) {
      await widget.store.touchServer(server.serverId);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('已重新连接 ${server.name}')),
        );
      }
    } else if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('仍然连不上 ${server.name}，请检查服务端是否在运行')),
      );
    }
  }

  /// 打开一条在线内容：文件夹进浏览页，视频直接播放。
  Future<void> _openEntry(HomeFeedEntry item) async {
    final entry = item.entry;
    if (!entry.isDir && entry.kind != 'video') {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('暂不支持播放 ${entry.kind} 类型')),
      );
      return;
    }
    final connection =
        widget.store.serverById(item.connection.serverId) ?? item.connection;
    await widget.store.touchServer(connection.serverId);
    if (!mounted) return;
    setState(() {});

    if (entry.isDir) {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => BrowseScreen(
            store: widget.store,
            connection: connection,
            initialPath: entry.path,
          ),
        ),
      );
    } else {
      final client = PavlClient(
        connection: connection,
        deviceId: widget.store.deviceId,
      );
      try {
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => PlayerScreen(
              store: widget.store,
              client: client,
              path: entry.path,
              fallbackTitle: entry.name,
            ),
          ),
        );
      } finally {
        client.close();
      }
    }
    if (!mounted) return;
    setState(() {});
    unawaited(_refresh());
  }

  /// 播放一条保存的播放连接。
  Future<void> _playStream(StreamSource stream) async {
    await widget.store.touchStream(stream.id);
    if (!mounted) return;
    setState(() {});
    await playStreamUrl(
      context,
      widget.store,
      url: stream.url,
      title: stream.title,
    );
    if (mounted) setState(() {});
  }

  /// 删除一条播放连接。
  Future<void> _deleteStream(StreamSource stream) async {
    await widget.store.removeStream(stream.id);
    if (mounted) setState(() {});
  }

  /// 打开设置页；返回后重新探测并刷新列表（里面可能增删了播放源）。
  Future<void> _showSettings() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SettingsScreen(store: widget.store),
      ),
    );
    if (!mounted) return;
    setState(() {});
    unawaited(_refresh());
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final feed = buildHomeFeed(
      servers: store.servers,
      entriesByServer: _entries,
      onlineServerIds: _online,
      serverOpenedAt: store.serverOpenedAt,
      streams: store.streams,
    );
    final rows = <Widget>[
      for (final item in feed.onlineEntries) _entryTile(item, offline: false),
      for (final stream in feed.streams)
        _StreamTile(
          key: ValueKey('stream-${stream.id}'),
          stream: stream,
          onPlay: () => unawaited(_playStream(stream)),
          onDelete: () => unawaited(_deleteStream(stream)),
        ),
      for (final item in feed.offlineEntries) _entryTile(item, offline: true),
    ];

    return Scaffold(
      backgroundColor: PavlColors.background,
      appBar: AppBar(
        automaticallyImplyLeading: false,
        toolbarHeight: 64,
        titleSpacing: 20,
        title: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(9),
              child: Image.asset(
                'assets/branding/logo_mark.png',
                width: 34,
                height: 34,
                filterQuality: FilterQuality.high,
              ),
            ),
            const SizedBox(width: 11),
            const Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'PAVL',
                  style: PavlText.title2,
                ),
                SizedBox(height: 1),
                Text(
                  'Play All Videos in Lan',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w400,
                    color: PavlColors.textDim,
                    letterSpacing: 0.2,
                    height: 1.2,
                  ),
                ),
              ],
            ),
          ],
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 20),
            child: IconButton(
              onPressed: _showSettings,
              style: IconButton.styleFrom(
                backgroundColor: PavlColors.fill,
                foregroundColor: PavlColors.text,
                minimumSize: const Size(38, 38),
                padding: const EdgeInsets.all(9),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                  side: const BorderSide(color: Color(0x14FFFFFF), width: 0.6),
                ),
                overlayColor: PavlColors.fillStrong,
              ),
              icon: const Icon(Icons.settings_outlined, size: 19),
            ),
          ),
        ],
      ),
      body: rows.isEmpty ? _emptyBody() : _listBody(rows),
    );
  }

  Widget _listBody(List<Widget> rows) {
    return ListView(
      padding: kPavlPagePadding,
      children: [
        PavlCard(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Column(
              children: [
                for (var i = 0; i < rows.length; i++) ...[
                  if (i > 0)
                    const Divider(
                      height: 1,
                      thickness: 0.6,
                      indent: 52,
                      color: PavlColors.separator,
                    ),
                  rows[i],
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _entryTile(HomeFeedEntry item, {required bool offline}) {
    final serverId = item.connection.serverId;
    return EntryTile(
      key: ValueKey(
        '${offline ? 'offline' : 'online'}-$serverId-${item.entry.path}',
      ),
      entry: item.entry,
      offlineSource: offline ? item.connection.name : null,
      reconnecting: offline && _reconnecting.contains(serverId),
      onTap: () {
        if (offline) {
          unawaited(_reconnect(item.connection));
        } else {
          unawaited(_openEntry(item));
        }
      },
    );
  }

  Widget _emptyBody() {
    final hasSources =
        widget.store.servers.isNotEmpty || widget.store.streams.isNotEmpty;
    if (_refreshing) {
      return const Center(child: CircularProgressIndicator());
    }
    if (!hasSources) {
      return PavlEmptyState(
        icon: Icons.cloud_off_outlined,
        title: '还没有播放源',
        message: '在设置 → 播放源中添加服务器或播放连接',
        actionLabel: '打开设置',
        onAction: _showSettings,
      );
    }
    return PavlEmptyState(
      icon: Icons.cloud_off_outlined,
      title: '没有可显示的内容',
      message: '源暂时没有返回共享内容，稍后再试一次。',
      actionLabel: '重试',
      actionIcon: Icons.refresh,
      onAction: () => unawaited(_refresh()),
    );
  }
}

/// 一台服务器的探测结果。
class _ServerResult {
  _ServerResult(this.serverId, {required this.online, this.entries});

  final String serverId;
  final bool online;
  final List<BrowseEntry>? entries;
}

/// 首页里的一条播放连接：标题与地址两行，右侧是播放与删除。
class _StreamTile extends StatelessWidget {
  const _StreamTile({
    super.key,
    required this.stream,
    required this.onPlay,
    required this.onDelete,
  });

  final StreamSource stream;
  final VoidCallback onPlay;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onPlay,
        borderRadius: BorderRadius.circular(PavlRadius.small),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Container(
                width: 32,
                height: 32,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: PavlColors.accent.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: const Icon(Icons.link, size: 17, color: PavlColors.accent),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      stream.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: PavlText.body.copyWith(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w400,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      stream.url,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: PavlText.footnote.copyWith(
                        color: PavlColors.textDim,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              _PlayPill(onTap: onPlay),
              const SizedBox(width: 2),
              IconButton(
                tooltip: '删除播放连接',
                onPressed: onDelete,
                icon: const Icon(
                  Icons.delete_outline,
                  size: 18,
                  color: PavlColors.textDim,
                ),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                style: IconButton.styleFrom(
                  minimumSize: const Size(32, 32),
                  padding: EdgeInsets.zero,
                  foregroundColor: PavlColors.textDim,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 「▶ 播放」药丸按钮。
class _PlayPill extends StatelessWidget {
  const _PlayPill({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: PavlColors.accent.withValues(alpha: 0.16),
      borderRadius: BorderRadius.circular(15),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(15),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.play_arrow, size: 15, color: PavlColors.accent),
              const SizedBox(width: 2),
              Text(
                '播放',
                style: PavlText.caption.copyWith(
                  fontSize: 12,
                  fontWeight: FontWeight.w400,
                  color: PavlColors.accent,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
