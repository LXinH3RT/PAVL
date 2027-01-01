/// 「设置 → 播放源 → 网络视频解析」组件。
///
/// 包含：yt-dlp 开关、自动下载/手动路径、托管 cookies.txt、浏览器登录态。
library;

import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import '../../app.dart';
import '../../player/ytdlp.dart';
import '../../store/app_store.dart';
import 'apple_ui.dart';

/// 网络视频解析设置区。
class YtDlpSettingsSection extends StatefulWidget {
  const YtDlpSettingsSection({super.key, required this.store});

  final AppStore store;

  @override
  State<YtDlpSettingsSection> createState() => YtDlpSettingsSectionState();
}

class YtDlpSettingsSectionState extends State<YtDlpSettingsSection> {
  final _pathController = TextEditingController();

  bool _downloading = false;
  int _received = 0;
  int _total = 0;
  int _lastProgressUpdate = 0;
  String? _downloadError;
  String? _pathError;
  String? _pathInfo;
  String? _cookieError;
  String? _version;
  bool _cookiesBusy = false;
  CookieStatus _cookieStatus = const CookieStatus();

  @override
  void initState() {
    super.initState();
    _pathController.text = widget.store.ytdlpPath;
    _cookieStatus = readManagedCookieStatus();
    unawaited(_refreshVersion());
  }

  @override
  void dispose() {
    _pathController.dispose();
    super.dispose();
  }

  Future<void> _refreshVersion() async {
    final path = resolveYtDlpExecutable(widget.store);
    if (path == null) {
      if (mounted) setState(() => _version = null);
      return;
    }
    final version = await readYtDlpVersion(path);
    if (!mounted) return;
    setState(() => _version = version);
  }

  Future<void> _setEnabled(bool value) async {
    setState(() => widget.store.ytdlpEnabled = value);
    await widget.store.save();
    if (value) await ensureToolReady();
  }

  /// 开启后确保有可用的 yt-dlp：已有就直接读版本，没有就自动下载。
  Future<void> ensureToolReady() async {
    if (!widget.store.ytdlpEnabled) return;
    if (resolveYtDlpExecutable(widget.store) != null) {
      await _refreshVersion();
      return;
    }
    if (_downloading) return;
    await _startDownload();
  }

  Future<void> _startDownload() async {
    if (_downloading) return;
    setState(() {
      _downloading = true;
      _received = 0;
      _total = 0;
      _lastProgressUpdate = 0;
      _downloadError = null;
      _pathError = null;
      _pathInfo = null;
    });
    try {
      final path = await downloadYtDlp(
        onProgress: (received, total) {
          if (!mounted) return;
          final now = DateTime.now().millisecondsSinceEpoch;
          if (now - _lastProgressUpdate < 120 && received != total) return;
          _lastProgressUpdate = now;
          setState(() {
            _received = received;
            _total = total;
          });
        },
      );
      if (!mounted) return;
      setState(() {
        _downloading = false;
        _downloadError = null;
        _pathInfo = '已下载 yt-dlp：$path';
      });
      await _refreshVersion();
    } on YtDlpDownloadException catch (error) {
      if (mounted) {
        setState(() {
          _downloading = false;
          _downloadError = error.message;
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _downloading = false;
          _downloadError = '下载 yt-dlp 失败：$error';
        });
      }
    }
  }

  Future<void> _applyPath() async {
    final raw = _pathController.text.trim();
    if (raw.isEmpty) {
      widget.store.ytdlpPath = '';
      await widget.store.save();
      if (!mounted) return;
      setState(() {
        _pathError = null;
        _pathInfo = '已改回使用自动下载的 yt-dlp';
        _version = null;
      });
      await _refreshVersion();
      return;
    }
    final file = File(raw);
    if (!await file.exists()) {
      if (mounted) {
        setState(() {
          _pathError = '找不到这个文件：$raw';
          _pathInfo = null;
        });
      }
      return;
    }
    widget.store.ytdlpPath = raw;
    await widget.store.save();
    if (!mounted) return;
    setState(() {
      _pathError = null;
      _pathInfo = '已保存 yt-dlp 路径';
      _version = null;
    });
    await _refreshVersion();
    if (!mounted) return;
    if (_version == null) {
      setState(() => _pathError = '这个文件无法运行或不是 yt-dlp：$raw');
    }
  }

  Future<void> _setBrowser(String? value) async {
    if (value == null) return;
    setState(() => widget.store.browserCookies = value);
    await widget.store.save();
  }

  Future<void> _saveCookieContent(String raw, {String? domain}) async {
    final result = normalizeCookieText(raw, domain: domain);
    if (!result.isValid) {
      if (mounted) setState(() => _cookieError = result.error);
      return;
    }
    try {
      await writeManagedCookies(result.content!);
      if (!mounted) return;
      setState(() {
        _cookieStatus = readManagedCookieStatus();
        _cookieError = null;
      });
      _toast('已保存登录 Cookie（${_cookieStatus.count} 条）');
    } catch (error) {
      if (mounted) setState(() => _cookieError = '保存 Cookie 失败：$error');
    }
  }

  Future<void> _importCookies() async {
    if (_cookiesBusy) return;
    setState(() {
      _cookiesBusy = true;
      _cookieError = null;
    });
    try {
      final file = await openFile(
        acceptedTypeGroups: [
          XTypeGroup(label: 'cookies.txt', extensions: ['txt']),
        ],
        confirmButtonText: '导入',
      );
      if (file == null) return;
      final raw = await file.readAsString();
      await _saveCookieContent(raw);
    } catch (error) {
      if (mounted) setState(() => _cookieError = '导入 Cookie 失败：$error');
    } finally {
      if (mounted) setState(() => _cookiesBusy = false);
    }
  }

  Future<void> _pasteCookies() async {
    final input = await showDialog<_CookiePasteInput>(
      context: context,
      builder: (_) => const _CookiePasteDialog(),
    );
    if (input == null || !mounted) return;
    await _saveCookieContent(input.text, domain: input.domain);
  }

  Future<void> _clearCookies() async {
    if (_cookiesBusy) return;
    setState(() => _cookiesBusy = true);
    try {
      await clearManagedCookies();
      if (!mounted) return;
      setState(() {
        _cookieStatus = const CookieStatus();
        _cookieError = null;
      });
      _toast('已清除登录 Cookie');
    } catch (error) {
      if (mounted) setState(() => _cookieError = '清除 Cookie 失败：$error');
    } finally {
      if (mounted) setState(() => _cookiesBusy = false);
    }
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  String get _toolStatusText {
    if (_downloading) return '正在下载 yt-dlp（约 20–30 MB）…';
    final custom = widget.store.ytdlpPath.trim();
    final path = resolveYtDlpExecutable(widget.store);
    if (path == null) {
      if (custom.isNotEmpty) {
        return '找不到手动指定的 yt-dlp：$custom。请检查路径，或点击「自动下载 yt-dlp」。';
      }
      return '还没有 yt-dlp 可执行文件：点击「自动下载 yt-dlp」，或手动下载后填写路径。';
    }
    final usingManagedFallback = custom.isNotEmpty && !File(custom).existsSync();
    final version = _version;
    final detail = version == null ? path : 'yt-dlp $version（$path）';
    return usingManagedFallback
        ? '手动指定的路径无效，正在使用自动下载的 yt-dlp：$detail'
        : '已找到 yt-dlp：$detail';
  }

  String _downloadText() {
    if (_total > 0) {
      final percent = (_received / _total * 100).clamp(0, 100).toStringAsFixed(0);
      return '正在下载 yt-dlp… $percent%（${_formatBytes(_received)} / ${_formatBytes(_total)}）';
    }
    return '正在下载 yt-dlp… ${_formatBytes(_received)}';
  }

  static String _formatBytes(int bytes) {
    if (bytes >= 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    if (bytes >= 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    return '$bytes B';
  }

  String _browserLabel(String value) {
    switch (value) {
      case 'chrome':
        return 'Chrome';
      case 'edge':
        return 'Edge';
      case 'firefox':
        return 'Firefox';
      case 'safari':
        return 'Safari';
      default:
        return '不使用';
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final hasTool = resolveYtDlpExecutable(store) != null;
    final needsAttention = cookieStatusNeedsAttention(_cookieStatus);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PavlCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              PavlSwitchRow(
                key: const ValueKey('ytdlp-switch'),
                title: '网页视频解析（yt-dlp）',
                infoText: '开启后，视频网站页面地址（如 B 站、虎牙、抖音等）会先交给 yt-dlp 解析出可播放的音视频流，再交给播放器；直链地址不受影响。yt-dlp 是第三方工具（Unlicense），约 20–30 MB，需要联网下载，也可以手动下载后在这里指定路径。',
                value: store.ytdlpEnabled,
                onChanged: _setEnabled,
              ),
              if (store.ytdlpEnabled) ...[
                const Divider(indent: 16, height: 1),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        _toolStatusText,
                        style: PavlText.footnote.copyWith(
                          color: hasTool
                              ? PavlColors.textDim
                              : PavlColors.warning,
                        ),
                      ),
                      if (_downloading) ...[
                        const SizedBox(height: 10),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(3),
                          child: LinearProgressIndicator(
                            value: _total > 0 ? _received / _total : null,
                            minHeight: 4,
                            backgroundColor: PavlColors.fill,
                            valueColor: const AlwaysStoppedAnimation(
                              PavlColors.accent,
                            ),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          _downloadText(),
                          style: PavlText.footnote.copyWith(
                            color: PavlColors.textDim,
                          ),
                        ),
                      ],
                      if (_downloadError != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                            _downloadError!,
                            style: PavlText.footnote.copyWith(
                              color: PavlColors.danger,
                            ),
                          ),
                        ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        children: [
                          OutlinedButton.icon(
                            onPressed: _downloading ? null : _startDownload,
                            icon: const Icon(Icons.download_outlined, size: 16),
                            label: Text(hasTool ? '重新下载 yt-dlp' : '自动下载 yt-dlp'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          Text(
                            'yt-dlp 路径',
                            style: PavlText.body.copyWith(fontSize: 13),
                          ),
                          const SizedBox(width: 2),
                          PavlInfoButton(
                            title: 'yt-dlp 路径',
                            message: '留空时使用 PAVL 自动下载到数据目录的那份（${managedYtDlpPath()}）。也可以从 github.com/yt-dlp/yt-dlp/releases 手动下载 yt-dlp.exe（macOS 为 yt-dlp_macos）后把完整路径填在这里。',
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _pathController,
                              style: PavlText.body.copyWith(fontSize: 13),
                              decoration: pavlInputDecoration(
                                hintText: '留空使用自动下载的那份；或填 yt-dlp.exe 完整路径',
                              ),
                              onSubmitted: (_) => _applyPath(),
                            ),
                          ),
                          const SizedBox(width: 8),
                          FilledButton(
                            onPressed: _applyPath,
                            child: const Text('保存路径'),
                          ),
                        ],
                      ),
                      if (_pathError != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                            _pathError!,
                            style: PavlText.footnote.copyWith(
                              color: PavlColors.danger,
                            ),
                          ),
                        ),
                      if (_pathInfo != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                            _pathInfo!,
                            style: PavlText.footnote.copyWith(
                              color: PavlColors.textDim,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
        const PavlSectionHeader(
          '登录 Cookie',
          infoText: 'Cookie 保存在客户端数据目录的 cookies.txt，只在本机使用：不上传 PAVL 服务端、不写日志。便携版的 cookies.txt 在 PAVL-data 文件夹里，把整个文件夹拷给别人时也会带走它，分享前可在下面一键清除。',
        ),
        PavlCard(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '托管 cookies.txt',
                            style: PavlText.body.copyWith(fontSize: 13.5),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            cookieStatusText(_cookieStatus),
                            style: PavlText.footnote.copyWith(
                              color: needsAttention
                                  ? PavlColors.warning
                                  : PavlColors.textDim,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (_cookiesBusy)
                      const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: _cookiesBusy ? null : _importCookies,
                      icon: const Icon(Icons.file_open_outlined, size: 16),
                      label: const Text('导入 cookies.txt'),
                    ),
                    OutlinedButton.icon(
                      onPressed: _cookiesBusy ? null : _pasteCookies,
                      icon: const Icon(Icons.content_paste, size: 16),
                      label: const Text('粘贴 Cookie 内容'),
                    ),
                    if (_cookieStatus.hasCookies)
                      TextButton(
                        onPressed: _cookiesBusy ? null : _clearCookies,
                        style: TextButton.styleFrom(
                          foregroundColor: PavlColors.danger,
                        ),
                        child: const Text('清除'),
                      ),
                  ],
                ),
                if (_cookieError != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      _cookieError!,
                      style: PavlText.footnote.copyWith(
                        color: PavlColors.danger,
                      ),
                    ),
                  ),
                const Divider(height: 28),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '浏览器登录态',
                        style: PavlText.body.copyWith(fontSize: 13.5),
                      ),
                    ),
                    PavlInfoButton(
                      title: '浏览器登录态',
                      message: '不使用：只使用上面的 cookies.txt。\n选择浏览器后，每次解析都会通过 yt-dlp --cookies-from-browser 读取该浏览器当前的登录态，PAVL 不保存 Cookie 副本；浏览器保持登录时登录态自动最新，退出登录后立即失效。读取失败时自动回退到 cookies.txt 并提示原因。\n\n注意：Chrome/Edge 在新版 Windows/macOS 上可能因 Cookie 加密策略读取失败；Firefox 通常最稳；macOS 首次读取可能弹出钥匙串授权。读取时通常需要浏览器未锁定 Cookie 数据库（必要时先关闭浏览器）。',
                    ),
                    DropdownButton<String>(
                      value: store.browserCookies,
                      underline: const SizedBox.shrink(),
                      style: PavlText.body.copyWith(
                        fontSize: 13.5,
                        color: PavlColors.text,
                      ),
                      dropdownColor: PavlColors.surfaceHigh,
                      items: const [
                        DropdownMenuItem(value: 'none', child: Text('不使用')),
                        DropdownMenuItem(value: 'chrome', child: Text('Chrome')),
                        DropdownMenuItem(value: 'edge', child: Text('Edge')),
                        DropdownMenuItem(value: 'firefox', child: Text('Firefox')),
                        DropdownMenuItem(value: 'safari', child: Text('Safari')),
                      ],
                      onChanged: _setBrowser,
                    ),
                  ],
                ),
                if (store.browserCookies != 'none')
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      '优先使用 ${_browserLabel(store.browserCookies)} 的登录态；读取失败时会回退到 cookies.txt（如果已导入）并提示原因。',
                      style: PavlText.footnote.copyWith(
                        color: PavlColors.textDim,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _CookiePasteInput {
  const _CookiePasteInput(this.text, this.domain);

  final String text;
  final String domain;
}

class _CookiePasteDialog extends StatefulWidget {
  const _CookiePasteDialog();

  @override
  State<_CookiePasteDialog> createState() => _CookiePasteDialogState();
}

class _CookiePasteDialogState extends State<_CookiePasteDialog> {
  final _text = TextEditingController();
  final _domain = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    _domain.dispose();
    super.dispose();
  }

  void _submit() {
    final result = normalizeCookieText(_text.text, domain: _domain.text);
    if (!result.isValid) {
      setState(() => _error = result.error);
      return;
    }
    Navigator.of(context).pop(_CookiePasteInput(_text.text, _domain.text));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('粘贴 Cookie'),
      content: SizedBox(
        width: 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '粘贴 cookies.txt 的完整内容（Netscape 格式），或浏览器请求头里的 Cookie（如 SESSDATA=...; bili_jct=...;）。不支持账号密码，请不要填写账号和密码。',
              style: PavlText.footnote.copyWith(
                color: PavlColors.textDim,
                height: 1.5,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _text,
              minLines: 5,
              maxLines: 8,
              style: PavlText.body.copyWith(fontSize: 13),
              decoration: pavlInputDecoration(
                hintText: '# Netscape HTTP Cookie File\n.bilibili.com\tTRUE\t/\tTRUE\t0\tSESSDATA\t...',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _domain,
              style: PavlText.body.copyWith(fontSize: 13),
              decoration: pavlInputDecoration(
                hintText: '适用域名（仅粘贴 Cookie 请求头时需要），如 .bilibili.com',
              ),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  _error!,
                  style: PavlText.footnote.copyWith(color: PavlColors.danger),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(onPressed: _submit, child: const Text('保存')),
      ],
    );
  }
}