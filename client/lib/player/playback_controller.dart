/// 播放器封装。
///
/// 把 media_kit 的 [Player] 包一层，职责是：
///   - 管理生命周期（创建、销毁）
///   - 播放进度节流上报（默认 15 秒一次，暂停/退出时立刻上报）
///   - 提供音轨字幕轨的选择与记忆
///   - 回写媒体信息（时长、分辨率、编码）到服务端，避免服务端依赖 ffprobe
///   - 播放期间持有屏幕唤醒锁，避免长片看到一半屏幕自己黑掉
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../api/pavl_client.dart';
import '../store/app_store.dart';
import '../util/app_log.dart';
import 'audio_balance.dart';
import 'track_prefs.dart';

/// 播放器封装。
class PlaybackController {
  PlaybackController({
    required this.client,
    required this.store,
    required this.mediaDetail,
  }) : prefs = TrackPrefs(client: client, store: store) {
    _init();
  }

  final PavlClient client;
  final AppStore store;
  final MediaDetail mediaDetail;

  /// 音轨字幕偏好的读写入口。
  final TrackPrefs prefs;

  late final Player _player = Player(
    configuration: const PlayerConfiguration(
      // 局域网直连，不需要额外缓冲。过大的 cache 反而让 seek 变慢。
      bufferSize: 32 * 1024 * 1024,
      // 关键：默认 false 时字幕由 Flutter widget 渲染，只能显示纯文本，
      // ASS 的定位、字号、颜色、特效全部丢失。改成 true 走 libass 在
      // 解码侧直接绘制进画面，与 mpv/VLC 的观感一致。
      libass: true,
      // 只允许必要的协议，减少被恶意文件触发的风险面。
      protocolWhitelist: ['file', 'http', 'https', 'tcp', 'tls', 'crypto', 'data'],
      // 默认只收 error 级。拉流失败时 libmpv 往往先在 warn/info 里说清原因
      // （HTTP 状态码、解封装失败），单靠 error 级几乎抓不到现场。
      logLevel: MPVLogLevel.info,
    ),
  );

  late final VideoController videoController = VideoController(_player);

  Player get player => _player;

  /// 上报进度的定时器。
  Timer? _reportTimer;

  /// 上一次上报的位置，避免重复上报同一个值。
  double _lastReported = -1;

  /// 是否已经回写过媒体信息。
  bool _metaReported = false;

  /// 媒体信息回写尝试次数，用于在没有分辨率的文件上收手。
  int _metaAttempts = 0;

  /// 是否已经播放到结尾。
  ///
  /// 一旦置真就不再回落：播放结束时会先上报 `finished: true`，随后用户退回
  /// 列表触发 [dispose] 的强制上报，那次调用默认 `finished: false`，如果不
  /// 记住这个状态就会把「已看完」改回「没看完」。
  bool _finished = false;

  /// 当前播放位置，界面上直接读。
  Duration position = Duration.zero;
  Duration duration = Duration.zero;

  /// 最后一次拿到的非空轨道列表。
  ///
  /// libmpv 在 `keep-open=yes` 下播完会把 track-list 清成只有 auto/no 两条
  /// 伪轨道，此时 [Player.state] 里已经查不到真实的音轨与字幕轨。用户常在
  /// 播完后才想切换轨道，所以要留一份快照。
  Tracks _lastTracks = const Tracks();

  /// 可用的轨道列表；播放结束后回落到上一次的快照。
  Tracks get tracks {
    final live = _player.state.tracks;
    if (live.audio.length > 2 || live.subtitle.length > 2) return live;
    return _lastTracks;
  }

  /// 是否已经销毁。异步的监视任务用它提前退出，避免碰已释放的播放器。
  bool _disposed = false;

  /// 是否已经在执行销毁流程，用于让 [dispose] 可以被重复调用。
  bool _tearingDown = false;

  /// 渲染/解码侧的失败原因，由日志流捕获，供超时提示使用。
  String? _renderError;

  /// 屏幕唤醒锁当前是否被持有。
  ///
  /// 用来避免对系统重复下发同一条指令：`playing` 事件在 seek、切轨、缓冲
  /// 恢复时会重复触发，每次都调一次平台通道没有意义。
  bool _wakeLockHeld = false;

  /// 播放器事件订阅，销毁时统一取消。
  final List<StreamSubscription<dynamic>> _subscriptions = [];

  /// 播放结束回调。
  final _completedController = StreamController<void>.broadcast();
  Stream<void> get onCompleted => _completedController.stream;

  /// 出错回调。
  final _errorController = StreamController<String>.broadcast();
  Stream<String> get onError => _errorController.stream;

  /// 用户调整音量后回调，用于把音量记在配置里，后续新播放沿用。
  ///
  /// 由播放页注入；拖动滑条时回调很密集，防抖与落盘由回调的持有方负责。
  /// 默认无操作，测试或没有配置的调用方不用管。
  void Function(double volume)? onVolumeChanged;

  /// 最近一次用户设定的音量。
  ///
  /// 拖动滑条的过程中界面直接读它，不会因播放器属性回读有延迟而跳。
  /// 初始值取本机记住的音量，旧版本没这一项时规整为 100。
  late final ValueNotifier<double> volumeNotifier =
      ValueNotifier<double>(normalizeVolume(store.volume));

  /// 当前音量读数。
  double get volume => volumeNotifier.value;

  /// 把音量应用到播放器并记录最新设定。
  ///
  /// 写属性之前先更新 [volumeNotifier]：滑条听的是它，若等异步
  /// setVolume 返回后才更新，中间几帧滑块会回弹。
  Future<void> setVolume(double volume) async {
    final next = normalizeVolume(volume);
    volumeNotifier.value = next;
    onVolumeChanged?.call(next);
    await _applyVolume(next);
  }

  Future<void> _applyVolume(double volume) async {
    try {
      await _player.setVolume(volume);
    } catch (error) {
      logLine('play', '设置音量失败：$error');
    }
  }

  /// 每次新播放（首次、上一个/下一个、自动连播）都新建播放器，libmpv
  /// 的音量随之回到 100；所以开始拉流前把记住的音量写回去，用户调过的
  /// 大小就跟着每部片走。
  ///
  /// 失败只记日志：音量设不上不该拦住播放。
  Future<void> _restoreVolume() async {
    final volume = volumeNotifier.value;
    try {
      await _player.setVolume(volume);
      logLine('play', '沿用上次音量 $volume');
    } catch (error) {
      logLine('play', '恢复音量失败：$error');
    }
  }

  /// 按设置安装或跳过音量平衡滤镜。
  ///
  /// 必须在 `open` 之前写入：`af` 是播放器属性，素材加载时滤镜图就要在。
  /// `setProperty` 不返回 mpv 错误码，所以写入后再读一次 `af` 确认属性确实
  /// 生效；读不到就只记日志、按原始音轨继续，不让均衡失败拦住播放。
  /// 只支持带 acompressor / alimiter 的随包 libmpv（见 third_party 下的
  /// 两个平台库）；旧版只有 equalizer 的内核会在这里明确记下未生效。
  Future<void> _applyAudioBalance() async {
    final af = audioBalanceFilter(store.audioBalance);
    if (af == null) {
      logLine('play', '音量平衡：设置已关闭');
      return;
    }
    final platform = _player.platform;
    if (platform is! NativePlayer) {
      logLine('play', '音量平衡：当前播放后端不支持，跳过');
      return;
    }
    try {
      await platform.setProperty('af', af);
      final applied = await platform.getProperty('af');
      if (applied.isEmpty) {
        logLine('play', '音量平衡：播放内核未接受滤镜，按原始音轨播放');
        return;
      }
      logLine('play', '音量平衡：已启用（压缩 + 限幅）');
    } catch (error) {
      logLine('play', '音量平衡：启用失败，按原始音轨播放：$error');
    }
  }

  void _init() {
    _subscriptions.add(_player.stream.position.listen((value) {
      position = value;
    }));
    _subscriptions.add(_player.stream.duration.listen((value) {
      duration = value;
    }));
    _subscriptions.add(_player.stream.tracks.listen((value) {
      // libmpv 在文件播放结束（keep-open）后会把 track-list 清空，之后再问
      // 就没有音轨了。用户往往正是播完之后才想换音轨/字幕，所以记住最后一次
      // 非空的轨道列表，供界面对话框回退使用。
      if (value.audio.length > 2 || value.subtitle.length > 2) {
        _lastTracks = value;
      }
    }));
    _subscriptions.add(_player.stream.completed.listen((completed) {
      if (completed) {
        unawaited(_onPlaybackCompleted());
      }
    }));
    // 屏幕唤醒锁跟着播放状态走：播放中持有，暂停、缓冲卡住、播放结束就放掉。
    // 用 state.playing 而不是自己记录开关，是因为用户可能用空格键、控制栏
    // 按钮或系统媒体键暂停，这三条路径都只会反映到播放器状态上。
    //
    // 这里不掺 `_finished` 判断：播完之后把进度往回拖再看一遍是常见操作，
    // 用完成标记挡住会让第二次播放失去唤醒锁。播完那一刻的释放由
    // [_onPlaybackCompleted] 负责。
    _subscriptions.add(_player.stream.playing.listen((playing) {
      unawaited(_setWakeLock(playing));
    }));
    _subscriptions.add(_player.stream.error.listen((message) {
      logLine('mpv', 'error: $message');
      _errorController.add(message);
    }));

    // libmpv 的原始日志。级别提到 info 后，拉流失败的原因（HTTP 状态码、
    // 解封装错误、解码器初始化失败）都会出现在这里；单靠 stream.error
    // 抓不到——media_kit 只转发少量的 error 前缀。
    _subscriptions.add(_player.stream.log.listen((entry) {
      if (entry.level != 'error' && entry.level != 'warn') return;
      logLine('mpv', '${entry.level}/${entry.prefix}: ${entry.text}');

      // 渲染侧的错误不走 media_kit 的转发白名单（file/ffmpeg/vd/ad/cplayer
      // /stream 之外的都被丢掉），用户只能看到黑屏。单独记下来，超时提示
      // 里带上，至少能判断是解码失败还是画不出来。
      // 只认渲染侧自己的报错。mkv 解封装器也会报 "Failed to create file
      // cache."（无害，画面照样出得来），按子串匹配会把它误当成渲染故障。
      if (entry.prefix.startsWith('libmpv_render') ||
          entry.text.contains('EGL surface') ||
          entry.text.contains('Failed to create EGL')) {
        _renderError ??= entry.text;
      }
    }));

    logLine('play', '打开 ${mediaDetail.path}（${mediaDetail.title}）');

    // 每 15 秒上报一次进度。太频繁会让服务端频繁写盘，太稀疏会在崩溃时丢进度。
    _reportTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      unawaited(_reportProgress());
    });
  }

  /// 打开媒体并从头或指定位置开始播放。
  Future<void> open({Duration? startAt}) async {
    final uri = client.streamUri(mediaDetail.path);
    logLine('play', '拉流 ${redactUri(uri)} 起点=$startAt');
    final stopwatch = Stopwatch()..start();
    // 起点交给 libmpv 的 start 属性，不在 open 之后再 seek。
    //
    // open 返回时 loadlist 只拿到了命令回执，文件还没真正开始解封装；此时
    // 发 seek 会因为还没有可跳转的时长而失败，media_kit 只把它写进日志，
    // 播放于是从 0 开始——「继续播放」在 macOS 上失效就是这个原因。start
    // 走 MPV_EVENT_HOOK，在文件加载完成的那一刻由 libmpv 自己跳到该位置，
    // 不经过命令队列。
    final resume = (startAt != null && startAt > Duration.zero) ? startAt : null;
    try {
      // 先写回记住的音量再开流：Player 是新建的，默认音量 100。
      // 放在这里而不是构造时，是为了让「写属性 → loadfile」有确定的先后，
      // 不依赖两个异步初始化任务谁先完成。
      await _restoreVolume();
      await _applyAudioBalance();
      await _player.open(
        Media(
          uri.toString(),
          httpHeaders: client.mediaHeaders,
          start: resume,
        ),
        play: true,
      );
    } catch (error) {
      logLine('play', 'open 失败：$error');
      rethrow;
    }

    // 恢复上次的音轨字幕选择。
    //
    // 不 await：切轨会让解码器重开一次，如果在 open 之后立刻切，画面会卡在
    // 黑屏（位置停在 0 不动）。让播放先真正跑起来再切。
    unawaited(_restoreTrackPreference());

    // 10 秒还拿不到时长，说明解封装没有完成。此时画面是全黑的，用户除了
    // 「打不开」什么也说不出，直接把现场写进日志，并把提示送到界面。
    unawaited(_watchFirstFrame(stopwatch));
  }

  /// 超时监视：解封装成功后，再确认视频帧是否真的解码出来了。
  ///
  /// 与之相对，[VideoParams] 在一帧解出来之前是空的。显卡驱动异常时，
  /// 时长与轨道都正常，画面却一直是黑的——这种情况用户完全说不出原因，
  /// 只能靠这里的判定把话讲清楚。
  Future<void> _watchFirstPicture(Stopwatch stopwatch) async {
    for (var i = 0; i < 40; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
      if (_disposed) return;
      final params = _player.state.videoParams;
      if (params.w != null && params.w! > 0) {
        logLine(
          'play',
          '首帧就绪，用时 ${stopwatch.elapsedMilliseconds} ms，'
              '${params.w}x${params.h} ${params.pixelformat ?? ''}',
        );
        return;
      }
    }
    if (_disposed) return;
    final render = _renderError;
    logLine(
      'play',
      '解封装成功但 10 秒内没有解出画面'
          '${render == null ? '' : '（$render）'}',
    );
    _errorController.add(
      render == null
          ? '视频已读取，但画面始终没有出来。这通常是显卡驱动或渲染初始化的问题，'
              '详细原因已写入日志。'
          : '视频已读取，但画面渲染失败：「$render」。'
              '这通常是显卡驱动或硬件解码的问题，详细原因已写入日志。',
    );
  }

  /// 超时监视：确认 libmpv 是否真的开始了解封装。
  ///
  /// 判超时不能只看时间：局域网慢或文件很大时，libmpv 会先缓冲一段再解析，
  /// 固定 10 秒会把「还在加载」误判成「加载失败」。这里先等 10 秒，若期间
  /// 观察到任何进展（有缓冲、位置在走、状态是播放中），就宽限到 30 秒。
  Future<void> _watchFirstFrame(Stopwatch stopwatch) async {
    const softTimeout = Duration(seconds: 10);
    const hardTimeout = Duration(seconds: 30);
    var waited = Duration.zero;
    var extended = false;

    while (waited < hardTimeout) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
      waited += const Duration(milliseconds: 250);
      if (_disposed) return;

      final state = _player.state;
      if (state.duration > Duration.zero) {
        logLine(
          'play',
          '解封装完成，用时 ${stopwatch.elapsedMilliseconds} ms，'
              '时长 ${state.duration}，'
              '视频轨 ${state.tracks.video.length}，'
              '音频轨 ${state.tracks.audio.length}',
        );
        // 解封装成功不等于画得出来：显卡侧创建渲染表面失败时，时长、轨道
        // 都正常，画面却始终是黑的。再等一小会儿看视频参数有没有填上。
        unawaited(_watchFirstPicture(stopwatch));
        return;
      }

      // 缓冲位置在推进才是真的「还在加载」；playing 在命令下发就是真，
      // 用它当进度会退化成无条件放宽到 30 秒。缓冲位置在推进说明数据
      // 确实在进来，把时限放宽，避免慢速网络被当成故障。
      if (!extended && waited >= softTimeout && state.buffer > Duration.zero) {
        extended = true;
        logLine(
          'play',
          '10 秒内还没解析出时长，但数据仍在进来'
              '（已缓冲 ${state.buffer}，缓冲中=${state.buffering}），'
              '继续等到 30 秒',
        );
      }
      if (!extended && waited >= softTimeout) break;
    }

    if (_disposed) return;
    final state = _player.state;
    final detail = '时长=${state.duration} / 缓冲=${state.buffer} / '
        '播放中=${state.playing} / 缓冲中=${state.buffering}';
    logLine('play', '${waited.inSeconds} 秒内未拿到时长，放弃等待（$detail）');
    final render = _renderError;
    _errorController.add(
      render == null
          ? '无法开始播放：服务端在 ${waited.inSeconds} 秒内没有返回可解析的媒体数据。'
              '请确认服务端仍在运行、防火墙没有拦住端口，'
              '详细原因已写入日志。'
          : '无法开始播放：解码器报告「$render」。'
              '这通常是显卡驱动或硬件解码初始化失败，'
              '详细原因已写入日志。',
    );
  }

  /// 等到播放真正开始（有时长且轨道已就绪）。
  ///
  /// `Player.open()` 返回时只代表命令已经下发，libmpv 还没扫描出 track-list，
  /// 此时按 id 匹配轨道必然落空；而太早切轨又会把解码卡住。这里等到
  /// `duration > 0` 说明解封装已经完成，再动手切换。
  Future<Tracks> _waitForTracks(Duration timeout) async {
    final started = _player.state.duration > Duration.zero;
    if (started) return _player.state.tracks;

    final completer = Completer<void>();
    late final StreamSubscription<Duration> sub;
    late final Timer timer;
    sub = _player.stream.duration.listen((value) {
      if (!completer.isCompleted && value > Duration.zero) {
        completer.complete();
      }
    });
    timer = Timer(timeout, () {
      if (!completer.isCompleted) completer.complete();
    });
    try {
      await completer.future;
    } finally {
      await sub.cancel();
      timer.cancel();
    }

    // 再等一下轨道列表，个别文件时长先到、轨道后到。
    var tracks = _player.state.tracks;
    for (var i = 0; i < 20; i++) {
      if (tracks.audio.length > 2 || tracks.subtitle.length > 2) break;
      await Future<void>.delayed(const Duration(milliseconds: 100));
      tracks = _player.state.tracks;
    }
    return tracks;
  }

  /// 恢复音轨与字幕选择。
  ///
  /// 按 id → 语言 → 标题的顺序匹配。只有 id 一个依据是不够的：同一部剧的
  /// 下一集常常换了轨序，id 对不上，用户会觉得「上次选的国语怎么没记住」。
  Future<void> _restoreTrackPreference() async {
    if (!store.rememberTracks) return;
    final pref = await prefs.get(mediaDetail.path);
    if (pref == null || pref.isEmpty) return;

    // 等 libmpv 把轨道扫出来，否则下面的匹配一定落空。
    final tracks = await _waitForTracks(const Duration(seconds: 6));

    // 音轨。
    final audio = pickTrack<AudioTrack>(
      tracks.audio.where((t) => !_isPseudoAudio(t)).toList(),
      preferredId: pref.audioId,
      preferredLang: pref.audioLang,
      preferredTitle: pref.audioTitle,
      idOf: (t) => t.id,
      langOf: (t) => t.language,
      titleOf: (t) => t.title,
      isDefaultOf: (t) => t.isDefault,
    );
    if (audio != null && audio.id != _player.state.track.audio.id) {
      await _player.setAudioTrack(audio);
    }

    // 外挂字幕优先：用户主动挑的 srt/ass 比内嵌轨更贴近意图。
    if (pref.subtitlePath != null && pref.subtitlePath!.isNotEmpty) {
      await _loadExternalSubtitle(pref.subtitlePath!);
      return;
    }
    if (pref.subtitleId == 'no') {
      await _player.setSubtitleTrack(SubtitleTrack.no());
      return;
    }
    if (pref.subtitleId != null ||
        pref.subtitleLang != null ||
        pref.subtitleTitle != null) {
      final subtitle = pickTrack<SubtitleTrack>(
        tracks.subtitle.where((t) => !_isPseudoSubtitle(t)).toList(),
        preferredId: pref.subtitleId,
        preferredLang: pref.subtitleLang,
        preferredTitle: pref.subtitleTitle,
        idOf: (t) => t.id,
        langOf: (t) => t.language,
        titleOf: (t) => t.title,
        isDefaultOf: (t) => t.isDefault,
      );
      if (subtitle != null) {
        await _player.setSubtitleTrack(subtitle);
      }
    }
  }

  /// 读出 libmpv 此刻真正在用的音轨与字幕。
  ///
  /// `Player.state.track` 记录的是「被显式设置过的那条」，不是「正在用的那
  /// 条」：media_kit 只在 setAudioTrack / setSubtitleTrack 里写它，track-list
  /// 扫描完成并不会回填。所以刚打开一部片、用户还没手动换过轨时，它一直是
  /// 默认的 `auto`，轨道面板据此判断就会出现「一个勾都不亮」。
  ///
  /// 这里直接问 libmpv 的 `aid` / `sid` 属性——那就是当前选中的轨道 id，
  /// `no` 表示关闭。只有还停在 `auto`（从未设置过）的那一侧才去问：用户手动
  /// 选过之后 state.track 已经是对的，而且外挂字幕的 id 是 uri 形式，问回来
  /// 反倒会把这个信息丢掉。
  Future<Track> resolveCurrentTrack() async {
    final current = _player.state.track;
    final audioKnown = current.audio.id != 'auto';
    final subtitleKnown = current.subtitle.id != 'auto';
    if (audioKnown && subtitleKnown) return current;

    final platform = _player.platform;
    // 只有原生实现能读属性；拿不到就按 state 原样返回，不影响播放。
    if (platform is! NativePlayer) return current;

    try {
      final aid = audioKnown ? '' : (await platform.getProperty('aid')).trim();
      final sid =
          subtitleKnown ? '' : (await platform.getProperty('sid')).trim();
      final available = tracks;

      AudioTrack? audio;
      if (aid.isNotEmpty && aid != 'no' && aid != 'auto') {
        for (final track in available.audio) {
          if (track.id == aid) {
            audio = track;
            break;
          }
        }
      }

      SubtitleTrack? subtitle;
      if (sid == 'no') {
        subtitle = SubtitleTrack.no();
      } else if (sid.isNotEmpty && sid != 'auto') {
        for (final track in available.subtitle) {
          if (track.id == sid) {
            subtitle = track;
            break;
          }
        }
      }

      return current.copyWith(audio: audio, subtitle: subtitle);
    } on Object catch (error) {
      logLine('player', '读取当前轨道失败：$error');
      return current;
    }
  }

  /// 挂载外挂字幕。
  Future<void> _loadExternalSubtitle(String path) async {
    final uri = client.subtitleUri(path);
    await _player.setSubtitleTrack(
      SubtitleTrack.uri(uri.toString()),
    );
  }

  /// 切换字幕轨。
  ///
  /// [track] 为 null 时关闭字幕。会记进偏好，下次打开同一部片（以及同剧的
  /// 下一集）自动恢复。
  Future<void> selectSubtitle(SubtitleTrack? track, {String? sidecarPath}) async {
    await _player.setSubtitleTrack(track ?? SubtitleTrack.no());
    if (!store.rememberTracks) return;
    // 音轨那条可能还停在 auto，用 [resolveCurrentTrack] 补成真实轨道，
    // 否则这次写入会把「用户本来在用的音轨」记成空，下次打开就不还原了。
    final current = await resolveCurrentTrack();
    await prefs.put(
      mediaDetail.path,
      describeTracks(
        audio: current.audio,
        subtitle: track,
        subtitlePath: sidecarPath,
      ),
    );
  }

  /// 切换音轨。
  Future<void> selectAudio(AudioTrack track) async {
    await _player.setAudioTrack(track);
    if (!store.rememberTracks) return;
    final subtitle = (await resolveCurrentTrack()).subtitle;
    // 当前挂的是外挂字幕时，id 是 uri 形式，不能当成内嵌轨记下来；外挂
    // 字幕路径已经单独存在偏好里，这里把 subtitle 一并交给 describeTracks
    // 反而会互相覆盖。
    final isExternal = subtitle.uri;
    await prefs.put(
      mediaDetail.path,
      describeTracks(
        audio: track,
        subtitle: isExternal ? null : subtitle,
      ),
    );
  }

  /// 设置倍速。0.5~2.0。
  Future<void> setRate(double rate) =>
      _player.setRate(rate.clamp(0.5, 2.0));

  Future<void> play() => _player.play();
  Future<void> pause() => _player.pause();
  Future<void> togglePlay() => _player.playOrPause();
  Future<void> seek(Duration to) => _player.seek(to);

  /// 播放结束：上报完成状态，并回写媒体信息。
  Future<void> _onPlaybackCompleted() async {
    // mpv 在 keep-open=yes 下会把 position 归零，直接用 0 上报会让记录看起来
    // 像是「从头开始看了一会儿」。既然已经确认播到结尾，就按总时长记账。
    if (duration > Duration.zero) {
      position = duration;
    }
    // 播完画面停在最后一帧，用户往往不会立刻关窗口，这时还压着唤醒锁会
    // 让整台机器整夜不睡。先记下终态再放锁：`playing` 在 keep-open 下可能
    // 仍是 true，若不先置位，紧接着到来的事件会把锁又申请回来。
    _finished = true;
    await _setWakeLock(false);
    await _reportProgress(force: true, finished: true);
    _completedController.add(null);
  }

  /// 设置屏幕唤醒锁。[enable] 为真时阻止系统休眠与熄屏。
  ///
  /// 失败不向上抛：唤醒锁是锦上添花，拿不到也就退回系统默认的熄屏行为，
  /// 不该让播放本身失败。真正出错时留在日志里，事后能查。
  Future<void> _setWakeLock(bool enable) async {
    // 销毁之后不再申请新锁；但释放必须放行——[dispose] 里正是先置
    // `_disposed` 再释放，这里若一并挡掉，锁就永远留在系统上。
    if (_disposed && enable) return;
    if (_wakeLockHeld == enable) return;
    // 先记状态再调平台通道。平台侧重复调用本身是幂等的，但这一层要保证
    // 连续两次 playing=true 只走一次通道；即使下面抛错，也不至于反复重试。
    _wakeLockHeld = enable;
    try {
      await WakelockPlus.toggle(enable: enable);
      logLine('play', '${enable ? '已申请' : '已释放'}屏幕唤醒锁');
    } catch (error) {
      logLine('play', '${enable ? '申请' : '释放'}屏幕唤醒锁失败：$error');
    }
  }

  /// 上报进度。位置没变就跳过，除非 [force]。
  Future<void> _reportProgress({bool force = false, bool finished = false}) async {
    final pos = position.inMilliseconds / 1000.0;
    final dur = duration.inMilliseconds / 1000.0;
    if (dur <= 0) return;
    // 播放过结尾是终态，后续的定时上报和退出上报都不能把它改回去。
    if (finished) _finished = true;
    // 刚打开就退出（或打开后没真正播起来）时位置还是 0，这时上报会把
    // 之前记下的进度冲掉，让用户下次从头开始。宁可不报也不能倒着写。
    if (pos < 1.0 && !_finished) return;
    if (!force && (pos - _lastReported).abs() < 1.0) return;
    _lastReported = pos;

    try {
      await client.putProgress(
        path: mediaDetail.path,
        position: pos,
        duration: dur,
        finished: _finished,
      );
      await _reportMetaIfNeeded();
    } on PavlApiError {
      // 进度上报失败不该打断播放，静默忽略。
    } on PavlNetworkError {
      // 网络抖动同理。
    }
  }

  /// 首次拿到时长后，把媒体信息回写给服务端。
  ///
  /// 服务端不装 ffprobe，这些信息只能由真正解码过文件的客户端提供。
  Future<void> _reportMetaIfNeeded() async {
    if (_metaReported) return;
    final state = _player.state;
    final meta = <String, Object?>{};
    if (state.duration > Duration.zero) {
      meta['duration'] = state.duration.inMilliseconds / 1000.0;
    }

    // 轨道列表里前两条是 libmpv 塞进来的 `auto`、`no` 伪轨道，它们的
    // w/h/codec 全是 null。直接取 first() 拿到的就是 auto，回写给服务端的
    // 只有时长，分辨率与编码永远缺。必须跳过这两条。
    final track = _firstRealVideo(state.tracks.video);
    if (track != null) {
      if (track.w != null) meta['width'] = track.w;
      if (track.h != null) meta['height'] = track.h;
      if (track.codec != null) meta['videoCodec'] = track.codec;
      if (track.fps != null) meta['fps'] = track.fps;
    }

    // 轨道信息来自解封装层，容器里不带显示尺寸时（部分 mkv 只写编码尺寸）
    // 这里就是空的。真解出画面之后 [VideoParams] 一定有准确的宽高，用它兜底
    // 比留空更有价值——服务端靠这个字段挑海报、算宽高比。
    if (meta['width'] == null) {
      final params = state.videoParams;
      if (params.w != null && params.w! > 0) {
        meta['width'] = params.w;
        meta['height'] = params.h;
      }
    }

    final audio = _firstRealAudio(state.tracks.audio);
    if (audio != null) {
      if (audio.codec != null) meta['audioCodec'] = audio.codec;
      if (audio.channelscount != null) meta['audioChannels'] = audio.channelscount;
    }
    if (meta.isEmpty) return;
    // 只有拿到分辨率才算「报完」。首次上报往往发生在解封装刚结束、轨道还没
    // 填全的时候，若此刻就收手，width/height 会永久缺失。
    if (meta['width'] != null) {
      _metaReported = true;
    } else if (_metaAttempts >= 3) {
      // 纯音频文件永远没有分辨率，重试三次后放弃，避免每 15 秒空转。
      _metaReported = true;
    }
    _metaAttempts++;
    try {
      await client.putMeta(mediaDetail.path, meta);
    } on PavlApiError {
      _metaReported = false;
    } on PavlNetworkError {
      _metaReported = false;
    }
  }

  /// 退出前调用：停止定时器、最后一次上报、释放播放器。
  ///
  /// 可以重复调用：界面退出时调一次，测试或异常路径上可能再调一次，第二次
  /// 直接返回。不做这层保护的话，[Player.dispose] 会断言失败，
  /// 报 `Assertion failed: [Player] has been disposed`，把调用方原本的
  /// 逻辑打断。
  Future<void> dispose() async {
    if (_tearingDown) return;
    _tearingDown = true;
    _disposed = true;
    logLine('play', '关闭播放器，停在 $position / $duration');
    // 释放唤醒锁放在最前面：后面几步都要碰播放器，任何一步抛错都不该让
    // 整台机器保持常亮。
    await _setWakeLock(false);
    _reportTimer?.cancel();
    _reportTimer = null;
    await _reportProgress(force: true);
    for (final sub in _subscriptions) {
      await sub.cancel();
    }
    _subscriptions.clear();
    await _completedController.close();
    await _errorController.close();
    await _player.dispose();
  }
}

/// 取第一条真实轨道，跳过 libmpv 塞进列表的 `auto` 与 `no`。
///
/// libmpv 的 track-list 开头固定是这两条伪轨道，id 分别是 `auto`、`no`，
/// 除 id 之外全是 null。判断不能只看 id——某些版本里伪轨道排在中间——所以
/// 两条规则一起用：id 命中伪轨道名，或者整条轨道没有任何可用信息。
bool _isPseudoTrack(VideoTrack t) =>
    t.id == 'auto' || t.id == 'no' || (t.codec == null && t.w == null);

bool _isPseudoAudio(AudioTrack t) =>
    t.id == 'auto' || t.id == 'no' || (t.codec == null && t.channelscount == null);

/// 字幕轨的伪轨道判定。
///
/// 不能复用视频那条：字幕轨的 `w`/`channelscount` 本来就是空的，按「没有
/// 可用信息」判会把真实字幕轨全误杀，所以这里只看 id。
bool _isPseudoSubtitle(SubtitleTrack t) => t.id == 'auto' || t.id == 'no';

VideoTrack? _firstRealVideo(List<VideoTrack> tracks) {
  for (final track in tracks) {
    if (!_isPseudoTrack(track)) return track;
  }
  return null;
}

AudioTrack? _firstRealAudio(List<AudioTrack> tracks) {
  for (final track in tracks) {
    if (!_isPseudoAudio(track)) return track;
  }
  return null;
}

/// 可用轨道列表的快照，供 UI 构建菜单。
class TrackOptions {
  TrackOptions({required this.audio, required this.subtitle});

  final List<AudioTrack> audio;
  final List<SubtitleTrack> subtitle;
}
