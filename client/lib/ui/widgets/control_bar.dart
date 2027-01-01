/// 播放控制条：进度条、播放暂停、时间、倍速、音量、字幕音轨、全屏。
///
/// 播放页在 [Video] 上显式传 `controls: NoVideoControls`（media_kit_video
/// 自带的常量，值就是 null）来关掉它默认那套自适应控制条 —— 默认控制条风格与
/// 本项目不一致，而且它自己会处理点击显隐，会和播放页的自动隐藏逻辑打架。
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../app.dart';
import '../../player/playback_controller.dart';
import 'apple_ui.dart';

/// 播放控制条上的快捷键提示。
///
/// macOS 笔记本和紧凑型键盘没有独立的 PageUp / PageDown 键，对应按键是
/// Fn+↑ / Fn+↓（全尺寸键盘同样可用）；Windows / Linux 上保留 PageUp / PageDown。
/// 提示文案必须随平台变化，不能把 PC 键盘上的键名直接显示给 Mac 用户。
String previousVideoShortcutHint(TargetPlatform platform) =>
    platform == TargetPlatform.macOS ? 'Fn+↑' : 'PageUp';

String nextVideoShortcutHint(TargetPlatform platform) =>
    platform == TargetPlatform.macOS ? 'Fn+↓' : 'PageDown';

/// 控制条。
class ControlBar extends StatefulWidget {
  const ControlBar({
    super.key,
    required this.controller,
    required this.fullscreen,
    this.onPrevious,
    this.onNext,
    required this.onToggleFullscreen,
    required this.onExit,
    required this.onSeekStart,
    required this.onSeekEnd,
    required this.onOpenTracks,
  });

  final PlaybackController controller;
  final bool fullscreen;
  /// 同目录的上一个/下一个视频；到边界时为 null，对应按钮置灰。
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;
  final VoidCallback onToggleFullscreen;
  final VoidCallback onExit;

  /// 用户开始拖动进度条，暂停自动隐藏。
  final VoidCallback onSeekStart;

  /// 拖动结束，恢复自动隐藏计时。
  final VoidCallback onSeekEnd;
  final VoidCallback onOpenTracks;

  @override
  State<ControlBar> createState() => _ControlBarState();
}

class _ControlBarState extends State<ControlBar> {
  /// 拖动过程中的临时位置，拖完才真正 seek。
  Duration? _dragging;

  /// 音量面板是否展开。
  bool _volumeOpen = false;

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    return StreamBuilder<Duration>(
      stream: controller.player.stream.position,
      builder: (context, _) {
        return StreamBuilder<bool>(
          stream: controller.player.stream.playing,
          builder: (context, playingSnapshot) {
            final playing = playingSnapshot.data ?? false;
            return StreamBuilder<Duration>(
              stream: controller.player.stream.duration,
              builder: (context, durationSnapshot) {
                final duration = durationSnapshot.data ?? Duration.zero;
                final position = _dragging ?? controller.position;
                return Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1040),
                      child: PavlGlass(
                        padding: const EdgeInsets.fromLTRB(18, 12, 18, 10),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _progressRow(position, duration),
                            const SizedBox(height: 2),
                            _buttonRow(playing),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            );
          },
        );
      },
    );
  }

  /// 进度条 + 时间。
  Widget _progressRow(Duration position, Duration duration) {
    final total = duration.inMilliseconds.toDouble();
    final current = position.inMilliseconds.toDouble().clamp(0.0, total);
    return Row(
      children: [
        Text(
          formatDuration(position),
          style: const TextStyle(
            fontSize: 11.5,
            color: Colors.white60,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 4,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6.5),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
              activeTrackColor: PavlColors.accent,
              inactiveTrackColor: Colors.white24,
              thumbColor: Colors.white,
              overlayColor: PavlColors.accent.withValues(alpha: 0.18),
            ),
            child: Slider(
              min: 0,
              max: total <= 0 ? 1 : total,
              value: total <= 0 ? 0 : current,
              onChangeStart: (_) => widget.onSeekStart(),
              onChanged: total <= 0
                  ? null
                  : (value) {
                      setState(() {
                        _dragging = Duration(milliseconds: value.round());
                      });
                    },
              onChangeEnd: total <= 0
                  ? null
                  : (value) {
                      final target = Duration(milliseconds: value.round());
                      setState(() => _dragging = null);
                      unawaited(widget.controller.seek(target));
                      widget.onSeekEnd();
                    },
            ),
          ),
        ),
        const SizedBox(width: 12),
        Text(
          formatDuration(duration),
          style: const TextStyle(
            fontSize: 11.5,
            color: Colors.white60,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }

  /// 按钮行。
  Widget _buttonRow(bool playing) {
    final platform = defaultTargetPlatform;
    return Row(
      children: [
        _iconButton(
          icon: Icons.skip_previous_rounded,
          size: 26,
          tooltip: '上一个（${previousVideoShortcutHint(platform)}）',
          onPressed: widget.onPrevious,
        ),
        _iconButton(
          icon: playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
          size: 30,
          highlight: true,
          tooltip: playing ? '暂停（空格）' : '播放（空格）',
          onPressed: () => unawaited(widget.controller.togglePlay()),
        ),
        _iconButton(
          icon: Icons.skip_next_rounded,
          size: 26,
          tooltip: '下一个（${nextVideoShortcutHint(platform)}）',
          onPressed: widget.onNext,
        ),
        const SizedBox(width: 4),
        _iconButton(
          icon: Icons.replay_10_rounded,
          tooltip: '后退 10 秒（←）',
          onPressed: () => unawaited(
            widget.controller.seek(
              widget.controller.position - const Duration(seconds: 10),
            ),
          ),
        ),
        _iconButton(
          icon: Icons.forward_10_rounded,
          tooltip: '前进 10 秒（→）',
          onPressed: () => unawaited(
            widget.controller.seek(
              widget.controller.position + const Duration(seconds: 10),
            ),
          ),
        ),
        const Spacer(),
        _rateButton(),
        const SizedBox(width: 4),
        _volumeButton(),
        const SizedBox(width: 4),
        _iconButton(
          icon: Icons.subtitles_outlined,
          tooltip: '字幕与音轨',
          size: 22,
          onPressed: widget.onOpenTracks,
        ),
        const SizedBox(width: 4),
        _iconButton(
          icon: widget.fullscreen
              ? Icons.fullscreen_exit_rounded
              : Icons.fullscreen_rounded,
          tooltip: widget.fullscreen ? '退出全屏（Esc）' : '全屏（F）',
          onPressed: widget.onToggleFullscreen,
        ),
      ],
    );
  }

  /// 倍速按钮，点开是 0.5~2.0 的档位。
  Widget _rateButton() {
    return StreamBuilder<double>(
      stream: widget.controller.player.stream.rate,
      // 这条流只在倍速变化时推事件。弹出菜单每次打开都会重新订阅，
      // 拿不到历史值就会落回 1.0，显示与真实倍速脱节。
      initialData: widget.controller.player.state.rate,
      builder: (context, snapshot) {
        final rate = snapshot.data ?? 1.0;
        return PopupMenuButton<double>(
          tooltip: '播放速度',
          initialValue: rate,
          onSelected: (value) => unawaited(widget.controller.setRate(value)),
          itemBuilder: (_) => const [
            PopupMenuItem(value: 0.5, child: Text('0.5x')),
            PopupMenuItem(value: 0.75, child: Text('0.75x')),
            PopupMenuItem(value: 1.0, child: Text('1.0x  正常')),
            PopupMenuItem(value: 1.25, child: Text('1.25x')),
            PopupMenuItem(value: 1.5, child: Text('1.5x')),
            PopupMenuItem(value: 1.75, child: Text('1.75x')),
            PopupMenuItem(value: 2.0, child: Text('2.0x')),
          ],
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              '${rate.toStringAsFixed(rate == rate.roundToDouble() ? 1 : 2)}x',
              style: const TextStyle(
                fontSize: 12,
                color: Colors.white,
                fontWeight: FontWeight.w400,
              ),
            ),
          ),
        );
      },
    );
  }

  /// 音量：点开是一个竖向滑条。
  Widget _volumeButton() {
    return PopupMenuButton<void>(
      tooltip: '音量',
      onOpened: () => setState(() => _volumeOpen = true),
      onCanceled: () => setState(() => _volumeOpen = false),
      onSelected: (_) => setState(() => _volumeOpen = false),
      itemBuilder: (_) => [
        PopupMenuItem<void>(
          enabled: false,
          height: 140,
          child: _volumeSlider(),
        ),
      ],
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Icon(
          _volumeOpen ? Icons.volume_up : Icons.volume_up_outlined,
          size: 22,
          color: Colors.white,
        ),
      ),
    );
  }

  Widget _volumeSlider() {
    return SizedBox(
      width: 200,
      // 直接听控制器记下的音量，不再从播放器的广播流回读：流不重放历史值，
      // 每次打开面板要手动塞初值；而控制器里的值在拖动时同步更新，
      // 不会回弹，也带着用户上次调整后保留下来的大小。
      child: ValueListenableBuilder<double>(
        valueListenable: widget.controller.volumeNotifier,
        builder: (context, volume, _) {
          return Row(
            children: [
              const Icon(Icons.volume_mute, size: 18, color: Colors.white70),
              Expanded(
                child: Slider(
                  value: volume.clamp(0, 100),
                  max: 100,
                  onChanged: (value) =>
                      unawaited(widget.controller.setVolume(value)),
                ),
              ),
              VolumeReadout(volume: volume),
            ],
          );
        },
      ),
    );
  }

  Widget _iconButton({
    required IconData icon,
    required String tooltip,
    required VoidCallback? onPressed,
    double size = 24,
    bool highlight = false,
  }) {
    final style = IconButton.styleFrom(
      foregroundColor: Colors.white,
      disabledForegroundColor: Colors.white24,
      iconSize: size,
      minimumSize: Size(highlight ? 40 : 36, highlight ? 40 : 36),
      padding: EdgeInsets.all(highlight ? 8 : 6),
      shape: highlight
          ? const CircleBorder()
          : RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
      backgroundColor:
          highlight ? Colors.white.withValues(alpha: 0.12) : Colors.transparent,
      overlayColor: Colors.white.withValues(alpha: 0.14),
    );
    return IconButton(
      tooltip: tooltip,
      iconSize: size,
      // 不可用时（第一个的上一个、最后一个的下一个）置灰，仍保留占位。
      onPressed: onPressed,
      style: style,
      icon: Icon(icon),
    );
  }
}

/// 音量读数。
///
/// 只限制最小宽度而不写死宽度：Windows 的「文本大小」辅助设置会抬高
/// [MediaQuery.textScaler]，固定 32 逻辑像素在放大字号下放不下「100」，
/// 三位数会折成两行（macOS 不随系统放大字号，所以那边看不到）。最小宽度
/// 让正常字号仍占 32 与滑条对齐，字号变大时数字按自然宽度撑开且不换行。
class VolumeReadout extends StatelessWidget {
  const VolumeReadout({super.key, required this.volume});

  final double volume;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 32),
      child: Text(
        volume.round().toString(),
        maxLines: 1,
        softWrap: false,
        textAlign: TextAlign.end,
        style: const TextStyle(fontSize: 12, color: Colors.white70),
      ),
    );
  }
}

/// 把时长格式化成 `mm:ss` 或 `h:mm:ss`。
String formatDuration(Duration d) {
  final total = d.inSeconds;
  final hours = total ~/ 3600;
  final minutes = (total % 3600) ~/ 60;
  final seconds = total % 60;
  final mm = minutes.toString().padLeft(2, '0');
  final ss = seconds.toString().padLeft(2, '0');
  if (hours > 0) return '$hours:$mm:$ss';
  return '$mm:$ss';
}
