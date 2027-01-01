/// 播放页。
///
/// 结构：全屏画面 + 叠在上面的控制层。控制层默认隐藏，鼠标移动或按键唤出，
/// 3 秒无操作自动淡出。全屏时隐藏标题栏。
///
/// 打开视频时会列出所在目录的视频，控制栏的「上一个 / 下一个」与播完后的
/// 自动连播都按这份同目录列表走；列表只有这一个视频时播完照旧退回列表。
/// 互联网流地址使用 [PlayerScreen.network]：没有服务端详情、同目录列表与
/// 续播记录，其余控制层与播放链路一致。
library;

import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:window_manager/window_manager.dart';

import '../api/pavl_client.dart';
import '../app.dart';
import '../player/folder_playlist.dart';
import '../player/ytdlp.dart';
import '../player/local_media.dart';
import '../player/hdr_native_surface.dart';
import '../player/playback_controller.dart';
import '../store/app_store.dart';
import '../util/app_log.dart';
import 'widgets/apple_ui.dart';
import 'widgets/control_bar.dart';
import 'widgets/resume_prompt.dart';
import 'widgets/track_menu.dart';

/// 播放页。
class PlayerScreen extends StatefulWidget {
  const PlayerScreen({
    super.key,
    required this.store,
    required this.client,
    required this.path,
    required this.fallbackTitle,
  })  : networkUrl = null,
        networkCaFile = null,
        localPath = null;

  /// 直接播放用户输入的互联网流地址。
  const PlayerScreen.network({
    super.key,
    required this.store,
    required String url,
    required String title,
    String? caFile,
  })  : client = null,
        path = '',
        fallbackTitle = title,
        networkUrl = url,
        networkCaFile = caFile,
        localPath = null;

  /// 直接播放本机文件（不经过 PAVL 服务端，不记进度）。
  const PlayerScreen.local({
    super.key,
    required this.store,
    required String path,
    required String title,
  })  : client = null,
        path = '',
        fallbackTitle = title,
        networkUrl = null,
        networkCaFile = null,
        localPath = path;

  final AppStore store;
  final PavlClient? client;
  final String path;

  /// 详情还没加载完时先显示的标题。
  final String fallbackTitle;

  /// 非空表示直连互联网流。
  final String? networkUrl;

  /// 随包 CA 证书的本地路径，交给 mpv 做 HTTPS 校验。
  final String? networkCaFile;

  /// 非空表示本地文件播放：值为初始视频的本地路径。
  final String? localPath;

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> {
  MediaDetail? _detail;
  PlaybackController? _controller;
  String? _error;

  /// 当前正在播放的路径。切到上一个/下一个时在本页内改它，不重新 push。
  String _path = '';

  /// 解析 B 站视频页面后拿到的真实标题；其它网络流与本地文件为 null。
  String? _streamTitle;

  /// 同目录视频列表，上一个/下一个与播完连播都从它取。
  FolderPlaylist _playlist = FolderPlaylist(paths: const [], index: -1);
  late final Future<void> _playlistReady;

  /// 切歌序号：连续切上一个/下一个或播完连播时，旧控制器迟到的完成、
  /// 错误与弹窗回调都不能再影响当前这一集。
  int _generation = 0;

  /// 原生 HDR 输出的宿主窗口（仅 Windows HDR 素材且切换成功时非空）。
  HdrNativeSurface? _hdrSurface;
  bool _nativeHdr = false;

  bool _controlsVisible = true;
  // 期望的全屏状态。按键处理里同步翻转，Esc 据此决定是退出全屏还是退出播放页。
  bool _fullscreen = false;
  // 最后一次成功应用到窗口上的全屏状态。
  bool _appliedFullscreen = false;

  // windowManager.setFullScreen 在 Windows 上会异步地多次改窗口尺寸，
  // 连续触发（连按 F / Esc、连点按钮）时多次调用会互相穿插。这里由
  // 一个循环把窗口串行地推到期望状态，期间重复触发被合并，只保留
  // 最新目标。
  Future<void>? _fullscreenSync;
  Timer? _hideTimer;

  @override
  void initState() {
    super.initState();
    _path = widget.localPath ?? widget.networkUrl ?? widget.path;
    _playlistReady = _loadPlaylist();
    _load();
  }

  @override
  void dispose() {
    _generation++;
    _hideTimer?.cancel();
    // 音量落盘还没到点时退出播放页：先把记下的值同步进内存，再立刻写盘，
    // 不等防抖计时器——dispose 返回后组件已卸载，计时器也不再可靠。
    if (_volumeSaveTimer != null) {
      _volumeSaveTimer!.cancel();
      _volumeSaveTimer = null;
      unawaited(_saveVolume());
    }
    final controller = _controller;
    _controller = null;
    final surface = _hdrSurface;
    _hdrSurface = null;
    // dispose 里要上报最后一次进度，不能 await，用 unawaited 让它跑完。
    if (controller != null) {
      // 先让 mpv 停下来并解码器退出，再销毁它正在绘制的宿主窗口。
      unawaited(
        controller.dispose().whenComplete(() {
          if (surface != null) {
            Future<void>.delayed(
              const Duration(milliseconds: 120),
              surface.close,
            );
          }
        }),
      );
    } else if (surface != null) {
      surface.close();
    }
    if (_appliedFullscreen || _fullscreen) {
      _fullscreen = false;
      unawaited(_syncFullscreen());
    }
    super.dispose();
  }

  /// 列当前目录，找出同目录的所有视频。
  Future<void> _loadPlaylist() async {
    // 本地文件：同目录视频组成播放列表，上一个/下一个与播完连播照常可用。
    if (widget.localPath != null) {
      try {
        final playlist = buildLocalPlaylist(_path);
        if (!mounted) return;
        setState(() => _playlist = playlist);
      } catch (_) {
        if (!mounted) return;
        setState(() {
          _playlist = FolderPlaylist.single(_path, name: localFileName(_path));
        });
      }
      return;
    }
    // 网络流没有同目录播放列表：不显示上一个 / 下一个，播完退回来源页。
    if (widget.networkUrl != null) return;
    final client = widget.client;
    if (client == null) return;
    final folder = parentFolderOf(widget.path);
    try {
      final entries = await client.browse(folder);
      if (!mounted) return;
      final playlist = FolderPlaylist.fromBrowse(entries, widget.path);
      // 当前项没有出现在视频列表里（目录里只剩音频/其它类型）：保留单条，
      // 至少不丢当前播放。
      _playlist = playlist.index < 0
          ? FolderPlaylist.single(widget.path, name: fileNameOf(widget.path))
          : playlist;
      if (mounted) setState(() {});
    } catch (error) {
      // 列目录失败时退化成只有当前视频的单条列表，不打断播放。
      if (!mounted) return;
      setState(() {
        _playlist =
            FolderPlaylist.single(widget.path, name: fileNameOf(widget.path));
      });
    }
  }

  /// [askResume] 为假时（切上一个/下一个、播完连播）不问续播、直接从头播，
  /// 避免弹窗挡住自动连播，也避免切集落在上次位置。
  Future<void> _load({bool askResume = true}) async {
    final generation = ++_generation;
    final networkUrl = widget.networkUrl;
    try {
      final MediaDetail? detail;
      final PlaybackController controller;
      final String? streamTitle;
      final String? streamNotice;
      if (widget.localPath != null) {
        // 本地文件：file:// URI 交给 libmpv 直接读盘；不经过服务端。
        detail = null;
        streamTitle = null;
        streamNotice = null;
        final filePath = _path;
        controller = PlaybackController.network(
          store: widget.store,
          url: Uri.file(filePath).toString(),
          title: _playlist.nameOf(filePath) ?? widget.fallbackTitle,
        );
      } else if (networkUrl != null) {
        detail = null;
        // 开启 yt-dlp 后，网页视频地址先解析成可播放的音视频流；
        // 直链或未开启时仍按原地址交给 libmpv 直接打开。
        ResolvedMedia? resolved;
        if (widget.store.ytdlpEnabled && shouldResolveWithYtDlp(networkUrl)) {
          resolved = await resolveWebStream(networkUrl, store: widget.store);
          if (!mounted || generation != _generation) return;
          logLine(
            'play',
            '已通过 yt-dlp 解析${resolved.isLive ? '直播' : '视频'}：${resolved.title}',
          );
        }
        streamTitle = resolved?.title;
        streamNotice = resolved?.notice;
        controller = PlaybackController.network(
          store: widget.store,
          url: resolved?.url ?? networkUrl,
          title: resolved?.title ?? widget.fallbackTitle,
          caFile: widget.networkCaFile,
          headers: resolved?.headers,
          audioUrl: resolved?.audioUrl,
        );
      } else {
        detail = await widget.client!.media(_path);
        if (!mounted || generation != _generation) return;
        streamTitle = null;
        streamNotice = null;
        controller = PlaybackController(
          client: widget.client!,
          store: widget.store,
          mediaDetail: detail,
        );
      }
      if (!mounted || generation != _generation) return;
      controller.onCompleted.listen((_) {
        if (!mounted || generation != _generation) return;
        unawaited(_onCompleted(generation));
      });
      controller.onError.listen((message) {
        if (!mounted || generation != _generation) return;
        if (_nativeHdr || _hdrSurface != null) _leaveNativeHdr();
        setState(() => _error = message);
      });
      controller.onVolumeChanged = _rememberVolume;
      // 只有 Windows 才尝试原生 D3D11 输出；其它平台与显式禁用时保持
      // 原来的纹理路径与 HDR→SDR 色调映射（onHdrDetected 为空即可）。
      if (Platform.isWindows &&
          Platform.environment['PAVL_NO_HDR_NATIVE'] != '1') {
        controller.onHdrDetected = () {
          if (!mounted || generation != _generation) return;
          unawaited(_tryNativeHdr(controller, generation));
        };
      }

      setState(() {
        _detail = detail;
        _streamTitle = streamTitle;
        _controller = controller;
        _error = null;
      });

      final notice = streamNotice;
      if (notice != null && notice.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(notice)),
          );
        });
      }

      var startAt = Duration.zero;
      if (askResume && detail != null) {
        // 询问是否从上次位置继续。
        final resume = await _resolveResumePosition(detail);
        if (!mounted || generation != _generation) return;
        if (resume != null) {
          final choice = await showDialog<Duration?>(
            context: context,
            barrierDismissible: false,
            builder: (_) => ResumePromptDialog(
              record: resume,
              title: detail!.title,
              crossDevice: widget.store.crossDeviceProgress,
            ),
          );
          if (!mounted || generation != _generation) return;
          startAt = choice ?? Duration.zero;
        }
      }

      await controller.open(startAt: startAt);
      if (!mounted || generation != _generation) return;
      _scheduleHide();
    } on StreamResolveException catch (error) {
      if (!mounted || generation != _generation) return;
      logLine('play', '解析播放地址失败：${error.message}');
      setState(() => _error = error.message);
    } on PavlApiError catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() => _error = error.message);
    } on PavlNetworkError catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() => _error = error.message);
    } catch (error, stack) {
      // 兜底：以前这里只接 Pavl 自己的两类异常，libmpv 初始化失败、原生
      // 层异常都会逃逸成未处理错误，界面停在黑屏上什么也不显示。
      logLine('play', '打开失败：$error');
      logLine('play', '堆栈：${stack.toString().split('\n').take(6).join(' | ')}');
      if (!mounted || generation != _generation) return;
      setState(() => _error = '播放器启动失败：$error');
    }
  }

  /// 当前这一集播完：同目录还有下一个就直接切过去，没有才退回列表。
  Future<void> _onCompleted(int generation) async {
    // 目录列表还在路上时先等它回来，避免短文件播完时误判成「没有下一个」。
    await _playlistReady;
    if (!mounted || generation != _generation || _controller == null) return;
    final next = _playlist.nextPath;
    if (next != null) {
      logLine('play', '播完，自动播放下一个：$next');
      unawaited(_switchTo(next));
      return;
    }
    // 已经是文件夹里的最后一个：播完自动退回列表。
    Navigator.of(context).maybePop();
  }

  /// 切到同一个文件夹里的另一个视频（按钮或播完自动连播）。
  Future<void> _switchTo(String path) async {
    if (path == _path) return;
    _leaveNativeHdr();
    final controller = _controller;
    _controller = null;
    _detail = null;
    _streamTitle = null;
    _error = null;
    _playlist = _playlist.withCurrent(path);
    setState(() => _path = path);
    if (controller != null) unawaited(controller.dispose());
    await _load(askResume: false);
  }

  /// 检测到 HDR 素材后尝试切到 Windows 原生 D3D11 交换链输出。
  ///
  /// 不成功（非 Windows、宿主窗口或 D3D11 输出不可用）时什么都不改，
  /// 播放继续走原有纹理 + 色调映射到 SDR 的路径。
  Future<void> _tryNativeHdr(PlaybackController controller, int generation) async {
    if (!Platform.isWindows || !mounted) return;
    if (generation != _generation || _controller != controller) return;
    if (_nativeHdr || _hdrSurface != null) return;
    if (Platform.environment['PAVL_NO_HDR_NATIVE'] == '1') {
      logLine('play', 'HDR：环境变量禁用原生输出，保持 SDR 纹理映射');
      return;
    }
    final surface = HdrNativeSurface();
    if (!surface.show()) return;
    final switched = await controller.switchToNativeHdr(surface.hostHwnd!);
    if (!switched ||
        !mounted ||
        generation != _generation ||
        _controller != controller) {
      surface.close();
      return;
    }
    setState(() {
      _hdrSurface = surface;
      _nativeHdr = true;
    });
    logLine('play', 'HDR：原生输出已生效，播放页改为透明背景 + 原生视频层');
  }

  /// 退出原生 HDR 输出，恢复 Flutter 纹理/不透明背景。
  void _leaveNativeHdr() {
    final surface = _hdrSurface;
    _hdrSurface = null;
    if (surface != null) {
      // 调用方紧接着会 dispose 旧控制器；稍等片刻再拆宿主窗口，避免 mpv
      // 还在往一个已销毁的 HWND 上提交帧。
      unawaited(
        Future<void>.delayed(
          const Duration(milliseconds: 150),
          surface.close,
        ),
      );
    }
    if (_nativeHdr && mounted) {
      setState(() => _nativeHdr = false);
    } else {
      _nativeHdr = false;
    }
  }

  /// 记住用户调整后的音量：内存里立刻生效，后续新播放都沿用，写盘合并防抖。
  ///
  /// 拖动滑条每帧都会触发回调，不能每次都写配置；只更新内存里的值，停止
  /// 调整 [_volumeSaveDelay] 后再落盘一次，调完马上切下一个也能读到最新值。
  Timer? _volumeSaveTimer;
  static const Duration _volumeSaveDelay = Duration(milliseconds: 400);

  void _rememberVolume(double volume) {
    widget.store.recordVolume(volume);
    _volumeSaveTimer?.cancel();
    _volumeSaveTimer = Timer(_volumeSaveDelay, () {
      unawaited(_saveVolume());
    });
  }

  /// 写盘。计时器与退出时的立即落盘可能几乎同时触发，[AppStore.save]
  /// 会把同一份配置的多次写入排成队列，这里不必再自己防并发。
  Future<void> _saveVolume() async {
    try {
      await widget.store.save();
    } catch (error) {
      logLine('ui', '保存音量失败：$error');
    }
  }

  void _playPrevious() {
    final path = _playlist.previousPath;
    if (path != null) unawaited(_switchTo(path));
  }

  void _playNext() {
    final path = _playlist.nextPath;
    if (path != null) unawaited(_switchTo(path));
  }

  /// 决定用哪条进度记录。
  ///
  /// 跨设备模式读服务端顶层 position（最近一次播放）；否则读本设备自己的记录。
  /// 服务端 /media 返回的 progress 是顶层那份，按设备的要单独查。
  Future<ProgressRecord?> _resolveResumePosition(MediaDetail detail) async {
    if (widget.store.crossDeviceProgress) {
      final record = detail.progress;
      if (record != null && record.worthResuming) return record;
      return null;
    }

    // 本地模式：本机记录优先。
    try {
      final own = await widget.client!.getProgress(
        detail.path,
        deviceId: widget.store.deviceId,
      );
      if (own != null && own.worthResuming) return own;
    } on PavlApiError {
      // 查不到就当没有记录。
    } on PavlNetworkError {
      // 网络问题同样降级为从头播。
    }
    return null;
  }

  void _scheduleHide() {
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(seconds: 3), () {
      if (!mounted) return;
      // 鼠标停在控制层上时不隐藏，避免想点按钮却消失了。
      setState(() => _controlsVisible = false);
    });
  }

  void _showControls() {
    if (!_controlsVisible) setState(() => _controlsVisible = true);
    _scheduleHide();
  }

  Future<void> _toggleFullscreen() async {
    _fullscreen = !_fullscreen;
    await _syncFullscreen();
  }

  Future<void> _syncFullscreen() {
    final pending = _fullscreenSync;
    if (pending != null) return pending;
    late final Future<void> tracked;
    tracked = _runFullscreenSync().whenComplete(() {
      if (identical(_fullscreenSync, tracked)) _fullscreenSync = null;
    });
    _fullscreenSync = tracked;
    return tracked;
  }

  Future<void> _runFullscreenSync() async {
    try {
      while (_appliedFullscreen != _fullscreen) {
        final target = _fullscreen;
        await windowManager.setFullScreen(target);
        _appliedFullscreen = target;
        if (mounted) setState(() {});
      }
    } catch (error) {
      logLine('play', '切换全屏失败：$error');
      _fullscreen = _appliedFullscreen;
    }
  }

  Future<void> _exit() async {
    if (_appliedFullscreen || _fullscreen) {
      _fullscreen = false;
      await _syncFullscreen();
    }
    if (mounted) Navigator.of(context).maybePop();
  }

  /// 键盘快捷键。
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final controller = _controller;
    if (controller == null) return KeyEventResult.ignored;

    switch (event.logicalKey) {
      case LogicalKeyboardKey.space:
        unawaited(controller.togglePlay());
        _showControls();
        return KeyEventResult.handled;
      case LogicalKeyboardKey.arrowLeft:
        unawaited(controller.seek(
          controller.position - const Duration(seconds: 10),
        ));
        _showControls();
        return KeyEventResult.handled;
      case LogicalKeyboardKey.arrowRight:
        unawaited(controller.seek(
          controller.position + const Duration(seconds: 10),
        ));
        _showControls();
        return KeyEventResult.handled;
      case LogicalKeyboardKey.arrowUp:
        unawaited(controller.setVolume(controller.volume + 5));
        _showControls();
        return KeyEventResult.handled;
      case LogicalKeyboardKey.arrowDown:
        unawaited(controller.setVolume(controller.volume - 5));
        _showControls();
        return KeyEventResult.handled;
      case LogicalKeyboardKey.keyF:
        unawaited(_toggleFullscreen());
        return KeyEventResult.handled;
      case LogicalKeyboardKey.pageUp:
        _playPrevious();
        _showControls();
        return KeyEventResult.handled;
      case LogicalKeyboardKey.pageDown:
        _playNext();
        _showControls();
        return KeyEventResult.handled;
      case LogicalKeyboardKey.escape:
        if (_fullscreen) {
          unawaited(_toggleFullscreen());
        } else {
          unawaited(_exit());
        }
        return KeyEventResult.handled;
      default:
        return KeyEventResult.ignored;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _nativeHdr ? Colors.transparent : Colors.black,
      body: Focus(
        autofocus: true,
        onKeyEvent: _onKey,
        child: MouseRegion(
          onHover: (_) => _showControls(),
          child: Stack(
            fit: StackFit.expand,
            children: [
              _videoLayer(),
              // 控制层：用 IgnorePointer 让隐藏时鼠标事件穿透到画面。
              //
              // 出错时整个控制层都不挂：它的渐变 Container 铺满全屏，鼠标一
              // 移进来 _showControls() 就把 _controlsVisible 置真，点击会被
              // 这层吃掉，错误页上的按钮就点不动了。
              if (_error == null)
                IgnorePointer(
                  ignoring: !_controlsVisible,
                  child: AnimatedOpacity(
                    opacity: _controlsVisible ? 1 : 0,
                    duration: const Duration(milliseconds: 200),
                    child: _controlLayer(),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _videoLayer() {
    if (_error != null) return _errorView();
    // 原生 HDR 输出：画面由 Flutter 窗口后方的 mpv 交换链提供，这里不画
    // 任何东西，让透明背景透出视频；控制层仍由 Flutter 绘制在上面。
    if (_nativeHdr) return const SizedBox.expand();
    final controller = _controller;
    if (controller == null) {
      return const Center(child: CircularProgressIndicator());
    }
    return Video(
      controller: controller.videoController,
      controls: NoVideoControls,
      fit: BoxFit.contain,
      // 字幕由 libass 直接画进画面，不需要 Flutter 侧再叠一层。
      subtitleViewConfiguration: const SubtitleViewConfiguration(visible: false),
    );
  }

  Widget _errorView() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 64,
                height: 64,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(18),
                ),
                child: const Icon(
                  Icons.error_outline,
                  size: 28,
                  color: PavlColors.danger,
                ),
              ),
              const SizedBox(height: 16),
              const Text(
                '无法播放',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w400,
                  color: Colors.white,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                _error!,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.68),
                  fontSize: 13,
                  height: 1.5,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                '日志：${logFile().path}',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.42),
                  fontSize: 11,
                ),
              ),
              const SizedBox(height: 20),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  OutlinedButton(
                    onPressed: _copyLogPath,
                    style: OutlinedButton.styleFrom(
                      backgroundColor: Colors.white.withValues(alpha: 0.10),
                      foregroundColor: Colors.white,
                      overlayColor: Colors.white.withValues(alpha: 0.08),
                    ),
                    child: const Text('复制日志路径'),
                  ),
                  const SizedBox(width: 10),
                  FilledButton(
                    onPressed: _exit,
                    child: const Text('返回'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _copyLogPath() async {
    await Clipboard.setData(ClipboardData(text: logFile().path));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('日志路径已复制')),
      );
    }
  }

  Widget _controlLayer() {
    final controller = _controller;
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color(0xCC000000),
            Color(0x00000000),
            Color(0x00000000),
            Color(0xE6000000),
          ],
          stops: [0.0, 0.22, 0.72, 1.0],
        ),
      ),
      child: SafeArea(
        child: Column(
          children: [
            _topBar(),
            const Spacer(),
            if (controller != null)
              ControlBar(
                controller: controller,
                fullscreen: _fullscreen,
                onPrevious: _playlist.hasPrevious ? _playPrevious : null,
                onNext: _playlist.hasNext ? _playNext : null,
                onToggleFullscreen: _toggleFullscreen,
                onExit: _exit,
                onSeekStart: () => _hideTimer?.cancel(),
                onSeekEnd: _scheduleHide,
                onOpenTracks: () => _openTrackMenu(controller),
              ),
          ],
        ),
      ),
    );
  }

  Widget _topBar() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
      child: Row(
        children: [
          PavlGlassIconButton(
            tooltip: '返回列表',
            onPressed: _exit,
            icon: Icons.arrow_back,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              _detail?.title.isNotEmpty == true
                  ? _detail!.title
                  : (_streamTitle ??
                      (_path == widget.path
                          ? widget.fallbackTitle
                          : (_playlist.nameOf(_path) ?? widget.fallbackTitle))),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 15,
                color: Colors.white,
                fontWeight: FontWeight.w400,
                letterSpacing: 0.1,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _openTrackMenu(PlaybackController controller) async {
    _hideTimer?.cancel();
    await showDialog<void>(
      context: context,
      builder: (_) => TrackMenuDialog(
        controller: controller,
        detail: _detail,
      ),
    );
    _scheduleHide();
  }
}
