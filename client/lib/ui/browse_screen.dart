/// 浏览页：目录树导航 + 视频列表 + 配对入口。
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../api/pavl_client.dart';
import '../app.dart';
import '../store/app_store.dart';
import '../util/app_log.dart';
import 'pair_dialog.dart';
import 'library_screen.dart';
import 'player_screen.dart';
import 'settings_screen.dart';
import 'stream_url_dialog.dart';
import 'widgets/apple_ui.dart';
import 'widgets/entry_tile.dart';

/// 浏览页。
class BrowseScreen extends StatefulWidget {
  const BrowseScreen({
    super.key,
    required this.store,
    required this.connection,
    this.initialPath = '',
    this.clientFactory,
  });

  final AppStore store;
  final ServerConnection connection;

  /// 打开时直接进入的目录，空串表示根。
  ///
  /// 首页把各源的共享内容平铺展示，点其中一个文件夹时用它直接进到该目录。
  final String initialPath;

  /// 构造 [PavlClient] 的工厂，仅测试注入用：默认按连接信息构造真实客户端，
  /// 测试里传入返回「立即失败客户端」的工厂，避免在 widget 测试里挂真实
  /// socket（FakeAsync 区间等不到真实网络事件）。
  final PavlClient Function(ServerConnection connection)? clientFactory;

  @override
  State<BrowseScreen> createState() => _BrowseScreenState();
}

class _BrowseScreenState extends State<BrowseScreen> {
  late PavlClient _client;
  late ServerConnection _connection;

  /// 当前目录路径，空串表示根。
  String _currentPath = '';
  List<BrowseEntry> _entries = const [];
  bool _loading = true;
  String? _error;
  String? _errorCode;

  /// 面包屑导航栈。
  final List<({String path, String name})> _crumbs = [];

  @override
  void initState() {
    super.initState();
    _connection = widget.connection;
    _client = _makeClient();
    _currentPath = widget.initialPath;
    _syncCrumbs(_currentPath);
    unawaited(_load(widget.initialPath));
  }

  @override
  void dispose() {
    _client.close();
    super.dispose();
  }

  /// 载入某个目录的列表。
  ///
  /// [rescan] 为真时先让服务端作废目录缓存再重扫一遍，用于工具栏的刷新
  /// 按钮。日常的进出目录不重扫：服务端的探测缓存本来就有时效，每次点开
  /// 一个文件夹都全库扫描会把交互拖慢。
  Future<void> _load(String path, {bool rescan = false}) async {
    setState(() {
      _loading = true;
      _error = null;
      _errorCode = null;
      // 立即更新路径与面包屑：这次加载即使失败（比如服务器断开），
      // 「上一级」与面包屑仍按目标路径继续可用，逐级退回根目录后
      // AppBar 会恢复默认的返回按钮（回首页），不会被困在失败页里。
      _currentPath = path;
      _syncCrumbs(path);
    });
    try {
      if (rescan) {
        final count = await _client.refresh();
        logLine('browse', '已让服务端重扫，共 $count 部');
      }
      final entries = await _client.browse(path);
      if (!mounted) return;
      setState(() {
        _entries = _sortEntries(entries);
        _loading = false;
      });
    } on PavlApiError catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = error.message;
        _errorCode = error.code;
      });
    } on PavlNetworkError catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = error.message;
      });
    }
  }

  /// 目录在前，组内保持服务端给的顺序。
  ///
  /// 排序规则只存在于服务端一套（见 `server/lib/sort_key.dart`）：汉字按拼音、
  /// 数字按数值、大小写不敏感。客户端如果再排一遍，两套规则一旦有出入，同一
  /// 批名称在不同层级就会排出不同顺序，而且改动一处要同步两处。
  ///
  /// 这里只做分组，不做比较：`List.sort` 不保证稳定，所以用两次遍历把目录和
  /// 文件各自按原序收集，避免组内顺序被重排。
  List<BrowseEntry> _sortEntries(List<BrowseEntry> entries) {
    final dirs = <BrowseEntry>[];
    final files = <BrowseEntry>[];
    for (final entry in entries) {
      (entry.isDir ? dirs : files).add(entry);
    }
    return [...dirs, ...files];
  }

  void _syncCrumbs(String path) {
    _crumbs.clear();
    if (path.isEmpty) return;
    final parts = path.split('/');
    var acc = '';
    for (final part in parts) {
      acc = acc.isEmpty ? part : '$acc/$part';
      _crumbs.add((path: acc, name: part));
    }
  }

  /// 是否处在「进入层」：首页直接点进来的那个文件夹（或根目录）。
  ///
  /// 进入层的返回按钮应该直接回首页——首页并没有浏览页根目录这一层，
  /// 再往上跳只会显示一个满是共享根目录的列表，看起来像「返回没有生效」。
  /// 只有进到更深的子目录，返回才逐级回上一级。
  bool get _atEntryOrRoot =>
      _currentPath.isEmpty || _currentPath == widget.initialPath;

  /// 左上角返回：进入层回首页，子目录回上一级。
  void _goBack() {
    if (_atEntryOrRoot) {
      Navigator.of(context).maybePop();
      return;
    }
    final parent = _currentPath.contains('/')
        ? _currentPath.substring(0, _currentPath.lastIndexOf('/'))
        : '';
    unawaited(_load(parent));
  }

  /// 配对流程。
  Future<void> _pair() async {
    final result = await showDialog<String>(
      context: context,
      builder: (_) => PairDialog(
        client: _client,
        serverName: _connection.name,
        deviceId: widget.store.deviceId,
        deviceName: widget.store.deviceName,
      ),
    );
    if (result == null || !mounted) return;

    _connection = _connection.copyWith(token: result);
    await widget.store.upsertServer(_connection);
    _client.close();
    _client = _makeClient();
    await _load(_currentPath);
  }

  /// 建客户端。
  ///
  /// 设备 id 一并给过去：服务端没设 PIN 时免鉴权，只能靠这个头认机器，
  /// 否则「哪台机器对哪部片选了什么轨」无从区分。
  PavlClient _makeClient() =>
      widget.clientFactory?.call(_connection) ??
      PavlClient(
        connection: _connection,
        deviceId: widget.store.deviceId,
      );

  /// 打开设置页。
  Future<void> _showSettings() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SettingsScreen(
          store: widget.store,
          connection: _connection,
        ),
      ),
    );
    if (!mounted) return;
    setState(() {});
  }

  /// 打开片库页：全库拉平按标题排，与按目录浏览互补。
  Future<void> _openLibrary() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => LibraryScreen(
          store: widget.store,
          client: _client,
        ),
      ),
    );
    // 片库页里可能播过片，回来刷新一下进度显示与目录内容。
    if (mounted) await _load(_currentPath);
  }

  /// 输入互联网流地址并直接播放。
  Future<void> _playUrl() => openNetworkStream(context, widget.store);

  /// 打开一个视频。
  Future<void> _openVideo(BrowseEntry entry) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PlayerScreen(
          store: widget.store,
          client: _client,
          path: entry.path,
          fallbackTitle: entry.name,
        ),
      ),
    );
    // 回到列表后刷新进度显示。
    if (mounted) await _load(_currentPath);
  }

  void _onTap(BrowseEntry entry) {
    if (entry.isDir) {
      unawaited(_load(entry.path));
      return;
    }
    if (entry.kind == 'video') {
      unawaited(_openVideo(entry));
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('暂不支持播放 ${entry.kind} 类型')),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: _titleRow(),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          tooltip: _atEntryOrRoot ? '返回首页' : '上一级',
          onPressed: _goBack,
        ),
        actions: [
          if (!_connection.paired)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: TextButton.icon(
                onPressed: _pair,
                style: TextButton.styleFrom(
                  backgroundColor: PavlColors.accent.withValues(alpha: 0.16),
                  foregroundColor: PavlColors.accent,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                  shape: const StadiumBorder(),
                  minimumSize: const Size(0, 30),
                  textStyle: TextStyle(
                    fontFamily: PavlFonts.ui,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w400,
                  ),
                ),
                icon: const Icon(Icons.key, size: 15),
                label: const Text('配对'),
              ),
            ),
          IconButton(
            tooltip: '片库',
            onPressed: _openLibrary,
            icon: const Icon(Icons.video_library_outlined),
          ),
          IconButton(
            tooltip: '播放网络地址',
            onPressed: _playUrl,
            icon: const Icon(Icons.link),
          ),
          IconButton(
            tooltip: '设置',
            onPressed: _showSettings,
            icon: const Icon(Icons.settings_outlined),
          ),
          IconButton(
            tooltip: '刷新',
            onPressed: _loading ? null : () => _load(_currentPath, rescan: true),
            icon: const Icon(Icons.refresh),
          ),
          const SizedBox(width: 6),
        ],
        bottom: _crumbs.isEmpty
            ? null
            : PreferredSize(
                preferredSize: const Size.fromHeight(34),
                child: _breadcrumbBar(),
              ),
      ),
      body: _body(),
    );
  }

  Widget _titleRow() {
    return Row(
      children: [
        const Icon(Icons.dns_outlined, size: 18, color: PavlColors.textDim),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            _connection.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: PavlText.title2,
          ),
        ),
      ],
    );
  }

  Widget _breadcrumbBar() {
    return Container(
      height: 34,
      alignment: Alignment.centerLeft,
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            _crumbChip('根目录', '', isFirst: true),
            for (final crumb in _crumbs) ...[
              const Icon(Icons.chevron_right, size: 14, color: PavlColors.tertiary),
              _crumbChip(crumb.name, crumb.path),
            ],
          ],
        ),
      ),
    );
  }

  Widget _crumbChip(String label, String path, {bool isFirst = false}) {
    final isCurrent = path == _currentPath;
    return InkWell(
      onTap: isCurrent ? null : () => _load(path),
      borderRadius: BorderRadius.circular(6),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12.5,
            color: isCurrent ? PavlColors.text : PavlColors.textDim,
            fontWeight: isCurrent ? FontWeight.w400 : FontWeight.normal,
          ),
        ),
      ),
    );
  }

  Widget _body() {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_errorCode == 'unauthorized' || _errorCode == 'invalid_token') {
      return _unauthorizedView();
    }
    if (_error != null) {
      return PavlEmptyState(
        icon: Icons.cloud_off_outlined,
        title: '无法读取目录',
        message: _error,
        actionLabel: '重试',
        actionIcon: Icons.refresh,
        onAction: () => _load(_currentPath),
        secondaryActionLabel: '返回首页',
        onSecondaryAction: () => Navigator.of(context).maybePop(),
      );
    }
    if (_entries.isEmpty) {
      return const PavlEmptyState(
        icon: Icons.folder_open_outlined,
        title: '这个文件夹是空的',
      );
    }
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 900),
        child: Padding(
          padding: kPavlPagePadding,
          child: PavlCard(
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(vertical: 5),
              itemCount: _entries.length,
              separatorBuilder: (_, __) => const Divider(
                height: 1,
                thickness: 0.6,
                indent: 52,
                color: PavlColors.separator,
              ),
              itemBuilder: (_, index) {
                final entry = _entries[index];
                return EntryTile(
                  entry: entry,
                  onTap: () => _onTap(entry),
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _unauthorizedView() {
    return PavlEmptyState(
      icon: Icons.lock_outline,
      title: '需要配对才能访问',
      message: '在「${_connection.name}」的托盘菜单里查看 PIN，再输入到配对框中。',
      actionLabel: '输入 PIN',
      actionIcon: Icons.key,
      onAction: _pair,
    );
  }
}
