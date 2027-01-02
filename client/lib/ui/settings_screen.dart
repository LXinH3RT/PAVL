/// 设置页。
///
/// 只留三类：播放行为、播放源与关于。音轨字幕的记忆开关在「播放」里，
/// 服务器与播放连接的添加、删除在「播放源」里，设备信息、服务器信息、
/// 许可与排查入口都在「关于」里。
///
/// 窗口窄到放不下侧栏时目录改到顶部横排，条目一个不少。桌面端现在的分辨率
/// 基本都用不到窄屏，但布局按宽度判断而不是按平台判断，将来上移动端时不用
/// 重写这一页。
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../api/discovery.dart';
import '../api/pavl_client.dart';
import '../app.dart';
import '../store/app_store.dart';
import '../util/app_log.dart';
import '../util/build_info.dart';
import '../util/platform_support.dart';
import 'source_settings.dart';
import 'update_dialog.dart';
import 'widgets/apple_ui.dart';

/// 随包分发的许可证文件。
///
/// 与仓库根的 `LICENSE` 必须逐字一致，`scripts/package.py` 打包前会比一遍，
/// 不一致就中止。客户端内嵌一份是为了让「关于 → 许可」不依赖安装目录里的
/// LICENSE.txt 还在不在：macOS 的许可放在 .app 外面，Windows 上也可能被单独删掉。
const String licenseAssetPath = 'assets/LICENSE.txt';

/// 设置页的分类。
///
/// 顺序按「多久动一次」排：播放行为最常调，关于基本只看一眼。
enum SettingsTab {
  playback('播放', Icons.play_circle_outline),
  sources('播放源', Icons.dns_outlined),
  about('关于', Icons.info_outline);

  const SettingsTab(this.label, this.icon);

  final String label;
  final IconData icon;

  /// 目录项自己的定位键。
  ///
  /// 按 key 找而不是按文案找：文案以后可能改，「播放」这种词在多处出现，
  /// 靠文字定位说不清点到的是哪一个。
  Key get tabKey => ValueKey('settings-tab-$name');

  /// 目录项与正文标题共用的字号来源。
  TextStyle? textStyle(BuildContext context) =>
      Theme.of(context).textTheme.titleMedium;
}

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.store,
    this.connection,
    this.initialTab,
    this.serverProbe,
    this.authCheck,
  });

  final AppStore store;

  /// 当前连接的服务器；从首页进入（尚未连接服务器）时为 null。
  ///
  /// 为 null 时只展示纯客户端设置：检查更新、许可与本机信息照常可用，
  /// 服务端版本与刮削配置不查询，「服务器」段只显示「未连接」。
  final ServerConnection? connection;

  /// 打开时落在哪一格，默认「播放」。
  final SettingsTab? initialTab;

  /// 探测一台服务器是否存在（`/api/v1/info`）；默认 [probeHost]，测试可注入。
  final Future<DiscoveredServer?> Function(String host, int port)? serverProbe;

  /// 校验某台服务器的令牌是否仍有效；默认走 `PavlClient.checkAuthorization`，
  /// 测试可注入。
  final Future<bool> Function(ServerConnection server)? authCheck;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final ScrollController _scroll = ScrollController();

  late SettingsTab _tab = widget.initialTab ?? SettingsTab.playback;

  /// 每台已保存服务器的在线探测结果，键是 serverId。
  final Map<String, _ServerProbe> _serverProbes = {};
  int _serverProbeGeneration = 0;

  /// 服务端的刮削配置。拿不到就保持 null，界面上只留客户端的显示开关。
  ScrapeConfig? _scrape;

  /// 是否正在把刮削配置写回服务端。改来源要串行发请求，避免几个开关同时改
  /// 时后发的把先发的覆盖掉。
  bool _scrapeBusy = false;

  @override
  void initState() {
    super.initState();
    _refreshServerProbes();
    _loadScrapeConfig();
  }

  @override
  void didUpdateWidget(SettingsScreen old) {
    super.didUpdateWidget(old);
    if (widget.initialTab != null && widget.initialTab != old.initialTab) {
      _tab = widget.initialTab!;
      if (_tab == SettingsTab.about) _refreshServerProbes();
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// 已配对的服务器（关于页只显示配对过的服务器）。
  List<ServerConnection> get _pairedServers =>
      widget.store.servers.where((server) => server.paired).toList(growable: false);

  /// 逐台探测已配对服务器：在线状态、版本、存储形态与配对是否仍有效。
  ///
  /// `/api/v1/info` 是免鉴权接口，用来判断在线并拿版本与存储形态；再用带
  /// 令牌的请求校验配对是否仍被服务端接受。多台并行探测，某台失败只影响
  /// 它自己的状态。
  Future<void> _refreshServerProbes() async {
    final generation = ++_serverProbeGeneration;
    final servers = _pairedServers;
    if (mounted) {
      setState(() {
        for (final server in servers) {
          _serverProbes[server.serverId] = const _ServerProbe();
        }
      });
    }
    final probe = widget.serverProbe ?? probeHost;
    await Future.wait(servers.map((server) async {
      DiscoveredServer? probed;
      try {
        probed = await probe(server.host, server.port);
      } catch (_) {
        probed = null;
      }
      var status = _ServerStatus.offline;
      if (probed != null) {
        var authorized = true;
        try {
          final injected = widget.authCheck;
          if (injected != null) {
            authorized = await injected(server);
          } else {
            final client = PavlClient(
              connection: server,
              deviceId: widget.store.deviceId,
            );
            try {
              authorized = await client.checkAuthorization();
            } finally {
              client.close();
            }
          }
          status = authorized
              ? _ServerStatus.online
              : _ServerStatus.unauthorized;
        } catch (_) {
          // 能取到 /info 但鉴权请求失败：按离线处理。
          status = _ServerStatus.offline;
        }
      }
      if (!mounted || generation != _serverProbeGeneration) return;
      setState(() {
        _serverProbes[server.serverId] = _ServerProbe(
          status: status,
          version: probed?.version,
          storage: probed?.storage,
        );
      });
    }));
  }

  /// 设置项的改动统一走这里：先改内存再存盘，存盘失败要告诉用户。
  ///
  /// 不 await 存盘就关页面的情况是真实存在的（用户拨完开关立刻按返回），
  /// 所以存盘交给 zone 自己跑完，界面不等它。
  void _persist(void Function() change) {
    setState(change);
    _save();
  }

  /// 问一次服务端的刮削配置。
  ///
  /// 失败只记日志：老服务端没有这几个接口，设置页不该因此报错，客户端的显示
  /// 开关照样能用。
  Future<void> _loadScrapeConfig() async {
    final connection = widget.connection;
    if (connection == null) return;
    final client = PavlClient(
      connection: connection,
      deviceId: widget.store.deviceId,
    );
    try {
      final config = await client.scrapeConfig();
      if (mounted) setState(() => _scrape = config);
    } catch (error) {
      logLine('ui', '读取刮削配置失败：$error');
    } finally {
      client.close();
    }
  }

  /// 把刮削配置写回服务端。
  ///
  /// 只在用户动服务端那几项时调用；客户端自己的显示开关走 [_persist]，不必
  /// 联网。
  Future<void> _saveScrapeConfig({
    bool? enabled,
    bool? autoMatch,
    List<String>? sources,
  }) async {
    if (_scrapeBusy) return;
    final connection = widget.connection;
    if (connection == null) return;
    setState(() => _scrapeBusy = true);
    final client = PavlClient(
      connection: connection,
      deviceId: widget.store.deviceId,
    );
    try {
      final config = await client.updateScrapeConfig(
        enabled: enabled,
        autoMatch: autoMatch,
        sources: sources,
      );
      if (mounted) setState(() => _scrape = config);
    } catch (error) {
      logLine('ui', '保存刮削配置失败：$error');
      if (mounted) {
        _toast('服务端没有接受这项改动：$error');
        // 失败时把界面拉回服务端的真实状态，别让开关停在没生效的位置。
        await _loadScrapeConfig();
      }
    } finally {
      client.close();
      if (mounted) setState(() => _scrapeBusy = false);
    }
  }

  Future<void> _save() async {
    try {
      await widget.store.save();
    } catch (error) {
      logLine('ui', '保存设置失败：$error');
      if (mounted) _toast('设置没能保存到磁盘：$error');
    }
  }

  void _toast(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  void _select(SettingsTab tab) {
    setState(() => _tab = tab);
    if (tab == SettingsTab.about) _refreshServerProbes();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _scroll.hasClients) _scroll.jumpTo(0);
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      body: LayoutBuilder(
        builder: (context, box) {
          final body = _pane(context);
          // 侧栏要 220，正文至少留 500 才不至于每行折三行。
          if (box.maxWidth < 720) {
            return Column(
              children: [
                Container(
                  color: PavlColors.sidebar,
                  child: _TabStrip(current: _tab, onSelect: _select),
                ),
                const Divider(height: 0.6),
                Expanded(child: body),
              ],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                width: 230,
                color: PavlColors.sidebar,
                child: _TabRail(current: _tab, onSelect: _select),
              ),
              const VerticalDivider(width: 0.6, thickness: 0.6),
              Expanded(child: body),
            ],
          );
        },
      ),
    );
  }

  /// 右侧内容区，只构建当前这一类的行。
  Widget _pane(BuildContext context) {
    return ListView(
      // 换分类等于换一页，滚动位置跟着归零。
      key: ValueKey('settings-pane-${_tab.name}'),
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 36),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 0, 4, 2),
                  child: Text(_tab.label, style: PavlText.title1),
                ),
                ..._rowsFor(_tab),
              ],
            ),
          ),
        ),
      ],
    );
  }

  List<Widget> _rowsFor(SettingsTab tab) {
    switch (tab) {
      case SettingsTab.playback:
        return [
          const PavlSectionHeader(
            '播放行为',
            padding: EdgeInsets.fromLTRB(4, 14, 4, 8),
          ),
          PavlGroup(
            children: [
              PavlSwitchRow(
                title: '跨设备同步进度',
                infoText: '关闭时使用本机保存的记录；打开后使用服务端最近一次保存的记录。',
                value: widget.store.crossDeviceProgress,
                onChanged: (value) => _persist(
                  () => widget.store.crossDeviceProgress = value,
                ),
              ),
              PavlSwitchRow(
                title: '音轨与字幕记忆',
                infoText: '关掉后不再记录选择，也不会自动切换。已经记下的内容仍保留，'
                    '重新打开开关就恢复生效。',
                value: widget.store.rememberTracks,
                onChanged: (value) => _persist(
                  () => widget.store.rememberTracks = value,
                ),
              ),
              PavlSwitchRow(
                key: const ValueKey('audio-balance-switch'),
                title: '音量平衡',
                infoText: '减少不同影片或场景之间的音量突变。'
                    '可能会缩小声音的动态范围。',
                infoWarn: true,
                value: widget.store.audioBalance,
                onChanged: (value) => _persist(
                  () => widget.store.audioBalance = value,
                ),
              ),
            ],
          ),
          const PavlSectionHeader('存储'),
          // 存储位置只做告知，不提供切换：跟着哪一边由服务端形态决定。
          PavlGroup(
            dividerIndent: 16,
            children: [_KvTile(label: '配置存储位置', value: _storageHint)],
          ),
          const PavlSectionHeader('片库'),
          PavlGroup(
            children: [
              PavlSwitchRow(
                title: '显示刮削信息',
                infoText: '刮削在服务端完成，此处只能关闭显示，'
                    '关闭刮削功能需要在服务端设置。',
                value: widget.store.useScrape,
                onChanged: (value) => _persist(
                  () => widget.store.useScrape = value,
                ),
              ),
              ..._scrapeRows(),
            ],
          ),
        ];

      case SettingsTab.sources:
        return [SourcesSettingsPane(store: widget.store)];

      case SettingsTab.about:
        return [
          const PavlSectionHeader(
            '应用',
            padding: EdgeInsets.fromLTRB(4, 14, 4, 8),
          ),
          PavlGroup(
            dividerIndent: 16,
            children: [
              _KvTile(
                label: '客户端版本',
                value: appVersion,
                onTap: () => showUpdateDialog(context),
              ),
              _LinkTile(
                title: '许可',
                onTap: _showLicense,
              ),
            ],
          ),
          const PavlSectionHeader('本机'),
          PavlGroup(
            dividerIndent: 16,
            children: [
              _KvTile(label: '设备名', value: widget.store.deviceName),
              _KvTile(label: '设备 ID', value: widget.store.deviceId),
              _KvTile(label: '数据目录', value: appDataDir().path),
              _KvTile(label: '平台', value: platformLabel),
            ],
          ),
          const PavlSectionHeader(
            '服务器',
            infoText: '只列出已配对的服务器；状态与版本在打开本页时逐台探测。'
                '绿点：在线且配对有效；红点：在线但配对已失效，需要重新配对；'
                '灰点：离线或正在检测。服务端更新在各服务器自己的托盘菜单里。',
          ),
          if (_pairedServers.isEmpty)
            PavlCard(
              padding: const EdgeInsets.all(16),
              child: Text(
                '还没有已配对的服务器。在「播放源」里填写 PIN 配对后会显示在这里。',
                style: PavlText.footnote.copyWith(color: PavlColors.textDim),
              ),
            )
          else ...[
            _serverSummary(),
            for (final server in _pairedServers)
              _ServerRow(
                server: server,
                probe: _serverProbes[server.serverId],
              ),
          ],
          const PavlSectionHeader('排查'),
          PavlCard(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    OutlinedButton(
                      onPressed: _copyLogPath,
                      child: const Text('复制日志路径'),
                    ),
                    OutlinedButton(
                      onPressed: _openLogFolder,
                      child: const Text('打开日志目录'),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: SelectableText(
                        logFile().path,
                        style: PavlText.footnote.copyWith(
                          color: PavlColors.textDim,
                        ),
                      ),
                    ),
                    if (!File(logFile().path).existsSync())
                      PavlInfoButton(
                        title: '日志',
                        message: '日志还没有生成，播放一次后就会出现。',
                      ),
                  ],
                ),
              ],
            ),
          ),
        ];
    }
  }

  /// 服务器区的汇总：已配对几台、各状态数量，以及刷新按钮。
  Widget _serverSummary() {
    final servers = _pairedServers;
    final loading = servers.any(
      (server) =>
          (_serverProbes[server.serverId]?.status ?? _ServerStatus.checking) ==
              _ServerStatus.checking,
    );
    int countOf(_ServerStatus status) => servers
        .where((server) => _serverProbes[server.serverId]?.status == status)
        .length;
    final online = countOf(_ServerStatus.online);
    final unauthorized = countOf(_ServerStatus.unauthorized);
    final offline = countOf(_ServerStatus.offline);
    final summary = StringBuffer('已配对 ${servers.length} 台');
    if (loading) {
      summary.write(' · 正在检测…');
    } else {
      summary.write(' · $online 台在线');
      if (unauthorized > 0) summary.write(' · $unauthorized 台配对已失效');
      if (offline > 0) summary.write(' · $offline 台离线');
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
      child: Row(
        children: [
          Expanded(
            child: Text(
              summary.toString(),
              style: PavlText.footnote.copyWith(color: PavlColors.textDim),
            ),
          ),
          TextButton.icon(
            onPressed: loading ? null : _refreshServerProbes,
            style: TextButton.styleFrom(
              minimumSize: const Size(0, 30),
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            ),
            icon: const Icon(Icons.refresh, size: 15),
            label: const Text('刷新'),
          ),
        ],
      ),
    );
  }

  /// 服务端刮削那几行。
  ///
  /// 老版本服务端没有 `/scrape/settings`，`_scrape` 会一直是 null —— 这时候
  /// 干脆不画这一段，而不是画一堆点不动的开关。
  List<Widget> _scrapeRows() {
    final scrape = _scrape;
    if (scrape == null) return const [];
    return [
      PavlSwitchRow(
        title: '服务端刮削',
        infoText: '开启后会自动联网进行信息抓取，关闭后，'
            '已经抓到的记录仍保留在服务端。客户端可设置不显示刮削信息。',
        value: scrape.enabled,
        onChanged: _scrapeBusy
            ? null
            : (value) => _saveScrapeConfig(enabled: value),
      ),
      if (scrape.enabled) ...[
        PavlSwitchRow(
          title: '自动匹配',
          infoText: '部分低吻合度内容需要手动选择。',
          value: scrape.autoMatch,
          onChanged: _scrapeBusy
              ? null
              : (value) => _saveScrapeConfig(autoMatch: value),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 2),
          child: Text(
            '信息来源',
            style: PavlText.subheadline.copyWith(
              color: PavlColors.textDim,
              fontWeight: FontWeight.w400,
            ),
          ),
        ),
        for (final option in scrape.availableSources)
          // 关掉最后一个源就没得刮了，禁掉这一格而不是让用户点了没反应。
          PavlCheckRow(
            title: option.label,
            value: scrape.sources.contains(option.id),
            onChanged: _scrapeBusy ||
                    (scrape.sources.length == 1 &&
                        scrape.sources.contains(option.id))
                ? null
                : (checked) => _toggleSource(option.id, checked),
          ),
        PavlFootnote(
          _scrapeStatusText(scrape),
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
          child: Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              OutlinedButton(
                onPressed: _scrapeBusy || scrape.running
                    ? null
                    : _runAutoScrape,
                child: Text(scrape.running ? '正在刮削' : '刮削整个片库'),
              ),
              OutlinedButton(
                onPressed: _scrapeBusy ? null : _clearScrape,
                child: const Text('清除刮削记录'),
              ),
            ],
          ),
        ),
      ],
    ];
  }

  String _scrapeStatusText(ScrapeConfig scrape) {
    final count = scrape.recordCount;
    if (scrape.running) {
      return '正在后台刮削，可继续浏览。';
    }
    if (count <= 0) {
      return '还没有刮削记录。';
    }
    return '已刮削 $count 部影片。';
  }

  /// 勾选或取消一个来源。
  ///
  /// 服务端要求至少留一个源，所以最后一个是禁用的；这里再兜一层，避免并发
  /// 点击把列表清空。
  void _toggleSource(String id, bool checked) {
    final scrape = _scrape;
    if (scrape == null) return;
    final next = [...scrape.sources];
    if (checked) {
      if (!next.contains(id)) next.add(id);
    } else {
      next.remove(id);
      if (next.isEmpty) return;
    }
    // 保持「豆瓣、IMDb、B站」的固定顺序，界面上勾选顺序不会来回跳。
    next.sort((a, b) => scrape.availableSources
        .indexWhere((e) => e.id == a)
        .compareTo(scrape.availableSources.indexWhere((e) => e.id == b)));
    _saveScrapeConfig(sources: next);
  }

  /// 让服务端在后台把整个片库扫一遍。
  Future<void> _runAutoScrape() async {
    final connection = widget.connection;
    if (connection == null) return;
    final client = PavlClient(
      connection: connection,
      deviceId: widget.store.deviceId,
    );
    try {
      final folders = await client.scrapeAuto();
      if (mounted) {
        _toast(folders > 0
            ? '已交给服务端处理 $folders 个文件夹，稍后回来看结果'
            : '片库里没有需要刮削的条目');
      }
    } catch (error) {
      logLine('ui', '启动刮削失败：$error');
      if (mounted) _toast('没能启动刮削：$error');
    } finally {
      client.close();
    }
  }

  /// 清空服务端保存的刮削记录。
  ///
  /// 二次确认：这会连海报一起删掉，重新刮要花不少时间。
  Future<void> _clearScrape() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('清除刮削记录'),
        content: const Text('会删除服务端保存的全部刮削信息与海报，需要重新刮削。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: PavlColors.danger),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('清除'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;

    final connection = widget.connection;
    if (connection == null) return;
    final client = PavlClient(
      connection: connection,
      deviceId: widget.store.deviceId,
    );
    try {
      await client.scrapeClear();
      if (!mounted) return;
      _toast('已清除');
      await _loadScrapeConfig();
    } catch (error) {
      logLine('ui', '清除刮削记录失败：$error');
      if (mounted) _toast('没能清除：$error');
    } finally {
      client.close();
    }
  }

  /// 「配置存储位置」那一行的说明：只回答「跟着谁走」。
  ///
  /// 形态怎么判定、为什么这么分属于实现细节，写在 README 里，不占设置页。
  String get _storageHint {
    final connection = widget.connection;
    if (connection == null || !connection.serverStoresPrefs) {
      return '跟随本机客户端目录';
    }
    final name = connection.name.trim();
    return name.isEmpty ? '跟随服务端目录' : '跟随“$name”目录';
  }

  /// 打开许可全文。
  ///
  /// 读的是随包分发的 asset，而不是安装目录里的 LICENSE.txt：那份文件在
  /// macOS 上位于 .app 之外，Windows 上也可能被单独删掉。
  Future<void> _showLicense() async {
    final String text;
    try {
      text = await rootBundle.loadString(licenseAssetPath);
    } catch (error) {
      logLine('ui', '读取许可证失败：$error');
      if (mounted) _toast('许可没能打开：$error');
      return;
    }
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => _LicenseDialog(text: text),
    );
  }

  Future<void> _copyLogPath() async {
    await Clipboard.setData(ClipboardData(text: logFile().path));
    if (mounted) _toast('日志路径已复制');
  }

  /// 在系统文件管理器里打开日志文件所在的目录。
  ///
  /// 目录可能还不存在（从没播放过），先建出来。打不开时退回「把路径复制到
  /// 剪贴板」，而不是弹一个用户看不懂的系统错误框。
  Future<void> _openLogFolder() async {
    final dir = logFile().parent;
    try {
      await dir.create(recursive: true);
    } catch (_) {
      // 建不出来时仍然试一下打开，由打开命令自己报错。
    }

    final opened = await openDirectoryInFileManager(dir.path);
    if (!opened) logLine('ui', '打开日志目录失败：${dir.path}');

    if (opened || !mounted) return;
    await Clipboard.setData(ClipboardData(text: dir.path));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('系统打不开文件管理器，路径已复制：${dir.path}'),
        duration: const Duration(seconds: 6),
      ),
    );
  }
}

/// 许可全文弹窗。
///
/// 条款是纯文本，内容比屏幕长，所以整块可滚动，并且允许选中复制——把某段
/// 条款贴到别处是常见需求。
class _LicenseDialog extends StatelessWidget {
  const _LicenseDialog({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context).size;
    return Dialog(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 680,
          maxHeight: media.height * 0.78,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 8, 10),
              child: Row(
                children: [
                  const Expanded(
                    child: Text('许可', style: PavlText.title2),
                  ),
                  IconButton(
                    tooltip: '关闭',
                    icon: const Icon(Icons.close, size: 19),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
                child: SelectableText(
                  text,
                  style: PavlText.body.copyWith(
                    fontSize: 12.5,
                    color: PavlColors.text,
                    height: 1.6,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 宽屏的左侧目录栏（macOS 系统设置式侧栏）。
class _TabRail extends StatelessWidget {
  const _TabRail({required this.current, required this.onSelect});

  final SettingsTab current;
  final ValueChanged<SettingsTab> onSelect;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(10, 12, 10, 12),
      children: [
        for (final tab in SettingsTab.values)
          Padding(
            padding: const EdgeInsets.only(bottom: 2),
            child: _TabTile(
              tab: tab,
              selected: tab == current,
              onTap: () => onSelect(tab),
            ),
          ),
      ],
    );
  }
}

/// 窄屏的顶部目录条：同一张表，横排。
class _TabStrip extends StatelessWidget {
  const _TabStrip({required this.current, required this.onSelect});

  final SettingsTab current;
  final ValueChanged<SettingsTab> onSelect;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      child: Row(
        children: [
          for (final tab in SettingsTab.values)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: _TabTile(
                tab: tab,
                selected: tab == current,
                onTap: () => onSelect(tab),
                compact: true,
              ),
            ),
        ],
      ),
    );
  }
}

/// 侧栏目录项：图标 + 文案，选中态用浅色强调底与强调色文字。
class _TabTile extends StatelessWidget {
  const _TabTile({
    required this.tab,
    required this.selected,
    required this.onTap,
    this.compact = false,
  });

  final SettingsTab tab;
  final bool selected;
  final VoidCallback onTap;

  /// 横排时按内容撑开，不占整行。
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final color = selected ? PavlColors.accent : PavlColors.text;
    final iconColor = selected ? PavlColors.accent : PavlColors.textDim;
    return Material(
      color: selected
          ? PavlColors.accent.withValues(alpha: 0.16)
          : Colors.transparent,
      borderRadius: BorderRadius.circular(PavlRadius.small),
      child: InkWell(
        key: tab.tabKey,
        onTap: onTap,
        borderRadius: BorderRadius.circular(PavlRadius.small),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 12 : 12,
            vertical: compact ? 8 : 9,
          ),
          child: Row(
            mainAxisSize: compact ? MainAxisSize.min : MainAxisSize.max,
            children: [
              Icon(tab.icon, size: 17, color: iconColor),
              const SizedBox(width: 9),
              Text(
                tab.label,
                style: PavlText.body.copyWith(
                  fontSize: 13.5,
                  color: color,
                  fontWeight: selected ? FontWeight.w400 : FontWeight.w400,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 「键：值」一行，值可以选中复制。
///
/// 设备 ID、数据目录这类东西是给排查用的，用户要能把它们贴到聊天窗口里，
/// 所以用 [SelectableText] 而不是普通 [Text]。
///
/// 传了 [onTap] 就整行可点并显示一个右箭头——版本号那两行靠它进更新检查。
class _KvTile extends StatelessWidget {
  const _KvTile({
    required this.label,
    required this.value,
    this.onTap,
  });

  final String label;
  final String value;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final row = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 标签按内容取宽，不写死像素：系统文字放大后固定宽度会把
          // 「客户端版本」折成两行。上限防止某个超长标签把值挤没。
          ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 96, maxWidth: 200),
            child: Padding(
              padding: const EdgeInsets.only(top: 1),
              child: Text(
                label,
                style: PavlText.body.copyWith(
                  fontSize: 13,
                  fontWeight: FontWeight.w400,
                  color: PavlColors.text,
                ),
              ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SelectableText(
                  value,
                  style: PavlText.body.copyWith(
                    fontSize: 13,
                    color: PavlColors.textDim,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
          if (onTap != null)
            const Padding(
              padding: EdgeInsets.only(left: 8, top: 2),
              child: Icon(Icons.chevron_right, size: 17, color: PavlColors.tertiary),
            ),
        ],
      ),
    );
    if (onTap == null) return row;
    return Material(
      color: Colors.transparent,
      child: InkWell(onTap: onTap, child: row),
    );
  }
}

/// 可点击的跳转行：标题 + 说明 + 右箭头（关于页「许可」）。
class _LinkTile extends StatelessWidget {
  const _LinkTile({
    required this.title,
    required this.onTap,
  });

  final String title;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      style: PavlText.body.copyWith(fontWeight: FontWeight.w400),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right, size: 17, color: PavlColors.tertiary),
            ],
          ),
        ),
      ),
    );
  }
}

/// 一台已配对服务器的探测状态。
enum _ServerStatus { checking, online, unauthorized, offline }

/// 一台服务器的探测结果。
class _ServerProbe {
  const _ServerProbe({
    this.status = _ServerStatus.checking,
    this.version,
    this.storage,
  });

  final _ServerStatus status;
  final String? version;
  final String? storage;
}

/// 「关于 → 服务器」里的一台已配对服务器：一行紧凑展示
/// 状态点 + 名称 + 地址 + 存储形态 + 版本。
class _ServerRow extends StatelessWidget {
  const _ServerRow({required this.server, required this.probe});

  final ServerConnection server;
  final _ServerProbe? probe;

  @override
  Widget build(BuildContext context) {
    final status = probe?.status ?? _ServerStatus.checking;
    final version = (probe?.version ?? '').trim();
    final storage = probe?.storage ?? server.storage;
    final storageLabel = storage == 'installed'
        ? '安装版'
        : storage == 'portable'
            ? '便携版'
            : '—';
    final reachable = status == _ServerStatus.online ||
        status == _ServerStatus.unauthorized;
    final versionLabel = reachable && version.isNotEmpty ? version : '—';
    final dotColor = switch (status) {
      _ServerStatus.online => PavlColors.success,
      _ServerStatus.unauthorized => PavlColors.danger,
      _ServerStatus.checking || _ServerStatus.offline => PavlColors.tertiary,
    };
    final dotTip = switch (status) {
      _ServerStatus.online => '在线，配对有效',
      _ServerStatus.unauthorized => '在线，但配对已失效，需要重新配对',
      _ServerStatus.checking => '正在检测…',
      _ServerStatus.offline => '离线',
    };
    final metaStyle = PavlText.callout.copyWith(color: PavlColors.textDim);
    return PavlCard(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Row(
        children: [
          Tooltip(
            message: dotTip,
            child: Container(
              key: ValueKey('server-dot-${server.serverId}'),
              width: 10,
              height: 10,
              decoration: BoxDecoration(
                color: dotColor,
                shape: BoxShape.circle,
              ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            flex: 3,
            child: Text(
              server.name.isEmpty ? '未命名服务器' : server.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: PavlText.title2.copyWith(color: PavlColors.text),
            ),
          ),
          const SizedBox(width: 18),
          Expanded(
            flex: 4,
            child: Text(
              '${server.host}:${server.port}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: metaStyle,
            ),
          ),
          const SizedBox(width: 14),
          Text(storageLabel, style: metaStyle),
          const SizedBox(width: 16),
          Text(versionLabel, style: metaStyle),
        ],
      ),
    );
  }
}
