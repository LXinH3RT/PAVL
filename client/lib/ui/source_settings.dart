/// 「设置 → 播放源」页：直接在这一页填写服务器与播放连接，不再弹二级界面。
///
/// 上半部分两段表单：
///   - 服务器：地址、端口、PIN 三个输入框和「连接」按钮；
///   - 播放连接：流媒体地址或本地文件/文件夹路径输入框和「添加」按钮。
/// 下半部分列出已保存的服务器与播放连接，供删除。首页不显示服务器行，
/// 服务器的删除统一在这里做。
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../api/discovery.dart';
import '../api/pavl_client.dart';
import '../app.dart';
import '../player/local_media.dart';
import '../player/stream_url.dart';
import '../player/ytdlp.dart';
import '../store/app_store.dart';
import '../util/app_log.dart';
import '../util/platform_support.dart';
import 'widgets/apple_ui.dart';
import 'widgets/ytdlp_settings.dart';

/// 「播放源」设置分类的正文。
class SourcesSettingsPane extends StatefulWidget {
  const SourcesSettingsPane({super.key, required this.store});

  final AppStore store;

  @override
  State<SourcesSettingsPane> createState() => _SourcesSettingsPaneState();
}

class _SourcesSettingsPaneState extends State<SourcesSettingsPane> {
  final _host = TextEditingController();
  final _port = TextEditingController(text: '8765');
  final _pin = TextEditingController();
  final _pinFocus = FocusNode();
  final _url = TextEditingController();
  final _ytdlpKey = GlobalKey<YtDlpSettingsSectionState>();

  String? _serverError;
  String? _serverInfo;
  String? _urlError;
  bool _busy = false;

  @override
  void dispose() {
    _host.dispose();
    _port.dispose();
    _pin.dispose();
    _pinFocus.dispose();
    _url.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final saved = _savedRows();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const PavlSectionHeader(
          '服务器',
          infoText: '地址填服务端的 IP 或主机名；PIN 在服务端托盘菜单里查看。',
        ),
        PavlCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _fieldRow(
                label: '地址',
                child: TextField(
                  controller: _host,
                  enabled: !_busy,
                  style: PavlText.body.copyWith(fontSize: 13.5),
                  decoration: pavlInputDecoration(
                    hintText: '192.168.1.10',
                    prefixIcon: const Icon(Icons.dns_outlined, size: 17),
                  ),
                  onSubmitted: (_) => _pinFocus.requestFocus(),
                ),
              ),
              const Divider(indent: 16, height: 1),
              _fieldRow(
                label: '端口',
                child: TextField(
                  controller: _port,
                  enabled: !_busy,
                  style: PavlText.body.copyWith(fontSize: 13.5),
                  decoration: pavlInputDecoration(hintText: '8765'),
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                ),
              ),
              const Divider(indent: 16, height: 1),
              _fieldRow(
                label: 'PIN',
                child: TextField(
                  controller: _pin,
                  focusNode: _pinFocus,
                  enabled: !_busy,
                  obscureText: true,
                  maxLength: 6,
                  style: PavlText.body.copyWith(fontSize: 13.5),
                  decoration: pavlInputDecoration(
                    hintText: '六位数字',
                    counterText: '',
                  ),
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  onSubmitted: (_) => _submitServer(),
                ),
              ),
              const Divider(indent: 16, height: 1),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                child: Row(
                  children: [
                    Expanded(
                      child: _serverInfo == null
                          ? const SizedBox.shrink()
                          : Text(
                              _serverInfo!,
                              style: PavlText.footnote.copyWith(
                                color: PavlColors.success,
                              ),
                            ),
                    ),
                    if (_serverInfo != null) const SizedBox(width: 12),
                    FilledButton(
                      onPressed: _busy ? null : _submitServer,
                      child: _busy
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Text('连接'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (_serverError != null)
          PavlFootnote(
            _serverError!,
            color: PavlColors.danger,
            padding: const EdgeInsets.fromLTRB(4, 7, 4, 0),
          ),
        const PavlSectionHeader(
          '播放连接',
          infoText: '支持 HTTP(S)、RTMP(S)、RTSP(S) 网络地址，视频网站页面地址'
              '（B 站、虎牙等，需要开启下方的 yt-dlp 解析），以及本机文件/文件夹路径'
              '（如 D:\\视频\\示例.mp4；文件夹按文件名顺序播放其中的视频）。',
        ),
        PavlCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _fieldRow(
                label: '地址',
                child: TextField(
                  controller: _url,
                  enabled: !_busy,
                  keyboardType: TextInputType.url,
                  textInputAction: TextInputAction.done,
                  style: PavlText.body.copyWith(fontSize: 13.5),
                  decoration: pavlInputDecoration(
                    hintText: 'https://example.com/live/stream.m3u8 或 D:\\视频\\示例.mp4',
                    prefixIcon: const Icon(Icons.public, size: 17),
                    suffixIcon: IconButton(
                      tooltip: '粘贴',
                      icon: const Icon(Icons.content_paste, size: 16),
                      onPressed: _pasteUrl,
                    ),
                  ),
                  onChanged: (_) {
                    if (_urlError != null) setState(() => _urlError = null);
                  },
                  onSubmitted: (_) => _submitUrl(),
                ),
              ),
              const Divider(indent: 16, height: 1),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                child: Row(
                  children: [
                    Expanded(
                      child: const SizedBox.shrink(),
                    ),
                    FilledButton(
                      onPressed: _busy ? null : _submitUrl,
                      child: const Text('添加'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (_urlError != null)
          PavlFootnote(
            _urlError!,
            color: PavlColors.danger,
            padding: const EdgeInsets.fromLTRB(4, 7, 4, 0),
          ),
        const PavlSectionHeader(
          '网络视频解析',
          infoText: '网页视频地址（B 站、虎牙、抖音等）需要 yt-dlp 解析：开启后可自动下载 yt-dlp，也可以手动下载后指定路径。解析需要联网；登录后才能观看或更高清晰度的内容，可在下方配置 Cookie。',
        ),
        YtDlpSettingsSection(key: _ytdlpKey, store: store),
        const PavlSectionHeader(
          '已保存的源',
          infoText: '首页按在线状态与最近打开时间排序；离线服务器的内容点击后会尝试重连。',
        ),
        if (store.servers.isEmpty && store.streams.isEmpty)
          const PavlFootnote('还没有添加任何源。')
        else
          PavlCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < saved.length; i++) ...[
                  if (i > 0) const Divider(indent: 52, height: 1),
                  saved[i],
                ],
              ],
            ),
          ),
      ],
    );
  }

  /// 表单里的一行：左侧固定宽标签，右侧输入框。
  Widget _fieldRow({required String label, required Widget child}) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
      child: Row(
        children: [
          SizedBox(
            width: 58,
            child: Text(
              label,
              style: PavlText.body.copyWith(
                fontSize: 13,
                fontWeight: FontWeight.w400,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(child: child),
        ],
      ),
    );
  }

  List<Widget> _savedRows() {
    final store = widget.store;
    return [
      for (final server in store.servers)
        _SavedSourceRow(
          icon: Icons.dns_outlined,
          iconColor: PavlColors.textDim,
          title: server.name,
          subtitle: '${server.host}:${server.port}',
          tooltip: '删除服务器',
          onDelete: () => _deleteServer(server),
        ),
      for (final stream in store.streams)
        _SavedSourceRow(
          icon: Icons.link,
          iconColor: PavlColors.accent,
          title: stream.title,
          subtitle: stream.url,
          tooltip: '删除播放连接',
          onDelete: () => _deleteStream(stream),
        ),
    ];
  }

  Future<void> _pasteUrl() async {
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      final text = data?.text?.trim() ?? '';
      if (text.isEmpty || !mounted) return;
      _url.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
      setState(() => _urlError = null);
    } catch (_) {
      if (mounted) setState(() => _urlError = '读取剪贴板失败，请直接在输入框里粘贴');
    }
  }

  /// 用地址与 PIN 连接服务器：探活拿到 id，再配对换令牌并保存。
  Future<void> _submitServer() async {
    final host = _host.text.trim();
    final port = int.tryParse(_port.text.trim()) ?? 8765;
    final pin = _pin.text.trim();
    if (host.isEmpty) {
      setState(() {
        _serverError = '请填写服务器地址';
        _serverInfo = null;
      });
      return;
    }
    if (port <= 0 || port > 65535) {
      setState(() {
        _serverError = '端口要在 1 到 65535 之间';
        _serverInfo = null;
      });
      return;
    }
    if (pin.length != 6) {
      setState(() {
        _serverError = 'PIN 是服务端上的六位数字';
        _serverInfo = null;
      });
      _pinFocus.requestFocus();
      return;
    }
    setState(() {
      _busy = true;
      _serverError = null;
      _serverInfo = null;
    });
    try {
      final probed = await probeHost(host, port);
      if (!mounted) return;
      if (probed == null) {
        setState(() {
          _serverError = '连不上 $host:$port，检查服务端是否在运行、防火墙是否放行';
        });
        return;
      }
      final client = PavlClient(
        connection: ServerConnection(
          serverId: probed.serverId,
          name: probed.name,
          host: probed.host,
          port: probed.port,
          storage: probed.storage,
        ),
        deviceId: widget.store.deviceId,
      );
      try {
        final token = await client.pair(
          pin: pin,
          deviceId: widget.store.deviceId,
          deviceName: widget.store.deviceName,
          platform: platformTag,
        );
        final existing = widget.store.serverById(probed.serverId);
        await widget.store.upsertServer(
          ServerConnection(
            serverId: probed.serverId,
            name: probed.name,
            host: probed.host,
            port: probed.port,
            token: token,
            storage: probed.storage ?? existing?.storage,
          ),
        );
        logLine('net', '已添加服务器 ${probed.name}（${probed.host}:${probed.port}）');
        if (!mounted) return;
        _pin.clear();
        setState(() => _serverInfo = '已连接：${probed.name}');
      } finally {
        client.close();
      }
    } on PavlApiError catch (error) {
      logLine('net', '配对被拒绝：${error.code} ${error.message}');
      if (!mounted) return;
      setState(() {
        _serverError = switch (error.code) {
          'bad_pin' => 'PIN 不正确',
          'no_pin' => '服务端还没有设置 PIN',
          _ => error.message,
        };
      });
    } on PavlNetworkError catch (error) {
      logLine('net', '配对网络错误：${error.message}');
      if (!mounted) return;
      setState(() => _serverError = error.message);
    } catch (error) {
      logLine('net', '配对异常：$error');
      if (!mounted) return;
      setState(() => _serverError = '连接失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 校验地址并保存为播放连接。
  Future<void> _submitUrl() async {
    final result = parseStreamUrl(_url.text);
    if (!result.isValid) {
      setState(() => _urlError = result.error);
      return;
    }
    if (result.isLocal) {
      // 本地路径：添加时就确认文件/文件夹存在、文件夹里确实有视频。
      final target = resolveLocalPlayTarget(result.localPath!);
      if (!target.isValid) {
        setState(() => _urlError = target.error);
        return;
      }
    }
    final url = result.value;
    final title = result.isLocal
        ? streamTitleFromValue(url)
        : streamTitleFromUrl(result.uri!);
    final canonical = canonicalStreamTarget(url);
    if (widget.store.streams
        .any((e) => canonicalStreamTarget(e.url) == canonical)) {
      setState(() => _urlError = '这个播放地址已经添加过了');
      return;
    }
    if (!result.isLocal &&
        shouldResolveWithYtDlp(url) &&
        !widget.store.ytdlpEnabled) {
      final enable = await _askEnableYtDlp();
      if (!mounted) return;
      if (enable == null) return;
      if (enable) {
        widget.store.ytdlpEnabled = true;
        setState(() {});
        await widget.store.save();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _ytdlpKey.currentState?.ensureToolReady();
        });
      }
    }
    await widget.store.addStream(title: title, url: url);
    if (!mounted) return;
    _url.clear();
    setState(() => _urlError = null);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已添加播放连接：$title')),
    );
  }

  /// 添加网页视频地址时提醒开启 yt-dlp。
  ///
  /// 返回 null 表示取消添加；true 表示去开启（随后自动下载/使用已有 yt-dlp）；
  /// false 表示仍然按直链添加。
  Future<bool?> _askEnableYtDlp() {
    return showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('这个地址需要 yt-dlp 解析'),
        content: Text(
          '这是一个视频网站页面地址，不是直接的媒体流。播放它需要开启「网络视频解析」中的 yt-dlp：\n\n'
          '· PAVL 可以自动下载 yt-dlp（约 20–30 MB，需要联网）\n'
          '· 也可以手动下载 yt-dlp 后填写路径\n\n'
          '开启后，网页地址会交给 yt-dlp 解析；直链地址不受影响。',
          style: PavlText.callout.copyWith(height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('仍然添加'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('去开启'),
          ),
        ],
      ),
    );
  }

  Future<void> _deleteServer(ServerConnection server) async {
    await widget.store.removeServer(server.serverId);
    if (mounted) {
      setState(() {
        if (_serverInfo == '已连接：${server.name}') _serverInfo = null;
      });
    }
  }

  Future<void> _deleteStream(StreamSource stream) async {
    await widget.store.removeStream(stream.id);
    if (mounted) setState(() {});
  }
}

/// 已保存的源的一行：图标、标题与地址、删除按钮。
class _SavedSourceRow extends StatelessWidget {
  const _SavedSourceRow({
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.subtitle,
    required this.tooltip,
    required this.onDelete,
  });

  final IconData icon;
  final Color iconColor;
  final String title;
  final String subtitle;
  final String tooltip;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 9, 6, 9),
      child: Row(
        children: [
          SizedBox(
            width: 32,
            height: 32,
            child: Icon(icon, size: 19, color: iconColor),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: PavlText.body.copyWith(
                    fontSize: 14,
                    fontWeight: FontWeight.w400,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: PavlText.footnote.copyWith(
                    color: PavlColors.textDim,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: tooltip,
            onPressed: onDelete,
            icon: const Icon(
              Icons.delete_outline,
              size: 18,
              color: PavlColors.textDim,
            ),
          ),
        ],
      ),
    );
  }
}
