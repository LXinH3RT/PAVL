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
  });

  final AppStore store;

  /// 当前连接的服务器；从首页进入（尚未连接服务器）时为 null。
  ///
  /// 为 null 时只展示纯客户端设置：检查更新、许可与本机信息照常可用，
  /// 服务端版本与刮削配置不查询，「服务器」段只显示「未连接」。
  final ServerConnection? connection;

  /// 打开时落在哪一格，默认「播放」。
  final SettingsTab? initialTab;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final ScrollController _scroll = ScrollController();

  late SettingsTab _tab = widget.initialTab ?? SettingsTab.playback;

  /// 服务端版本。客户端存连接信息时只留了 id 与地址，版本没存，所以开这一
  /// 页时问一次 `/info`。那是免鉴权接口，不必带令牌。
  String? _serverVersion;

  /// 服务端的刮削配置。拿不到就保持 null，界面上只留客户端的显示开关。
  ScrapeConfig? _scrape;

  /// 是否正在把刮削配置写回服务端。改来源要串行发请求，避免几个开关同时改
  /// 时后发的把先发的覆盖掉。
  bool _scrapeBusy = false;

  @override
  void initState() {
    super.initState();
    _loadServerVersion();
    _loadScrapeConfig();
  }

  @override
  void didUpdateWidget(SettingsScreen old) {
    super.didUpdateWidget(old);
    if (widget.initialTab != null && widget.initialTab != old.initialTab) {
      _tab = widget.initialTab!;
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// 问一次服务端版本。失败不提示，这一格显示「未知」就够了。
  Future<void> _loadServerVersion() async {
    final connection = widget.connection;
    if (connection == null) return;
    final client = PavlClient(
      connection: connection,
      deviceId: widget.store.deviceId,
    );
    try {
      final info = await client.info();
      final version = info['version'];
      if (mounted && version is String) {
        setState(() => _serverVersion = version);
      }
    } catch (error) {
      logLine('ui', '读取服务端版本失败：$error');
    } finally {
      client.close();
    }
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
    final connection = widget.connection;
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
                subtitle: '关闭时只看本机自己的记录；打开后使用服务端保存的最近一次位置，'
                    '任何设备播过都会在这里继续。',
                value: widget.store.crossDeviceProgress,
                onChanged: (value) => _persist(
                  () => widget.store.crossDeviceProgress = value,
                ),
              ),
              PavlSwitchRow(
                title: '音轨与字幕记忆',
                subtitle: '关掉后不再记录选择，也不会自动切换。已经记下的内容仍保留，'
                    '重新打开开关就恢复生效。',
                value: widget.store.rememberTracks,
                onChanged: (value) => _persist(
                  () => widget.store.rememberTracks = value,
                ),
              ),
              PavlSwitchRow(
                key: const ValueKey('audio-balance-switch'),
                title: '音量平衡',
                subtitle: '自动压低过响的音效与配乐、抬高低音量片段，减少不同影片或场景之间'
                    '的音量突变。会缩小声音的动态范围；想保留原始动态时可以关掉，'
                    '音量滑块仍可照常调整。',
                value: widget.store.audioBalance,
                onChanged: (value) => _persist(
                  () => widget.store.audioBalance = value,
                ),
              ),
            ],
          ),
          PavlFootnote(
            widget.store.crossDeviceProgress
                ? '当前：打开视频时提示最近一次播放位置（可能来自别的设备）。'
                : '当前：打开视频时只提示这台设备自己的上次位置。',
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
                subtitle: '打开后片库里的文件夹行会显示海报、年份、评分与类型。'
                    '刮削本身在服务端做，关掉只是这台设备不再显示。',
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
                hint: '点击检查本地更新',
                onTap: () => showUpdateDialog(context),
              ),
              _KvTile(
                label: '服务端版本',
                value: _serverVersionText,
                hint: connection == null ? null : '服务端更新在它自己的托盘菜单里',
              ),
              _LinkTile(
                title: '许可',
                subtitle: 'PAVL 与第三方组件的许可条款',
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
          const PavlSectionHeader('服务器'),
          PavlGroup(
            dividerIndent: 16,
            children: [
              if (connection == null)
                const _KvTile(label: '状态', value: '未连接')
              else ...[
                _KvTile(label: '名称', value: connection.name),
                _KvTile(
                  label: '地址',
                  value: '${connection.host}:${connection.port}',
                ),
                _KvTile(
                  label: '状态',
                  value: connection.paired ? '已配对' : '未配对',
                ),
                _KvTile(label: '存储形态', value: _storageLabel),
              ],
            ],
          ),
          const PavlSectionHeader('排查'),
          PavlCard(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '播放出问题时，日志里会记下失败原因。点下面的按钮复制路径，'
                  '把 client.log 发过来即可定位。',
                  style: PavlText.footnote.copyWith(
                    color: PavlColors.textDim,
                    height: 1.55,
                  ),
                ),
                const SizedBox(height: 12),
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
                SelectableText(
                  '${logFile().path}'
                  '${File(logFile().path).existsSync() ? '' : '（还没有生成，播一次就会出现）'}',
                  style: PavlText.footnote.copyWith(color: PavlColors.textDim),
                ),
              ],
            ),
          ),
        ];
    }
  }

  /// 服务端版本。
  String get _serverVersionText {
    if (widget.connection == null) return '未连接';
    final version = _serverVersion;
    if (version == null || version.isEmpty) return '未知';
    return version;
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
        subtitle: '开启后服务端会按片名去豆瓣、IMDb、B站找海报与简介。'
            '关掉后不再联网，已经抓到的记录仍保留在服务端。',
        value: scrape.enabled,
        onChanged: _scrapeBusy
            ? null
            : (value) => _saveScrapeConfig(enabled: value),
      ),
      if (scrape.enabled) ...[
        PavlSwitchRow(
          title: '自动匹配',
          subtitle: '片库里出现新片时，只有片名高度吻合才自动采纳，'
              '拿不准的留给手动选择。',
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
      return '正在后台刮削，可以继续浏览，完成后回到这里看结果。';
    }
    if (count <= 0) {
      return '还没有刮到任何影片。点「刮削整个片库」开始，'
          '片名与文件名差别较大时可能找不到，可以再手动挑。';
    }
    return '已经刮到 $count 部影片。';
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
        content: const Text('会删掉服务端保存的全部刮削信息与海报，下次要重新刮。'),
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

  String get _storageLabel =>
      widget.connection?.serverStoresPrefs == true ? '安装版' : '便携版';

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
    this.hint,
  });

  final String label;
  final String value;
  final VoidCallback? onTap;

  /// 值下面的一行小字，只在可点时用得上。
  final String? hint;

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
                if (hint != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      hint!,
                      style: PavlText.footnote.copyWith(
                        color: PavlColors.tertiary,
                      ),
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
    this.subtitle,
    required this.onTap,
  });

  final String title;
  final String? subtitle;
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
                    if (subtitle != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        subtitle!,
                        style: PavlText.footnote.copyWith(
                          color: PavlColors.textDim,
                        ),
                      ),
                    ],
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
