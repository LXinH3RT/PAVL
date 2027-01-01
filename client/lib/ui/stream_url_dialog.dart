/// 互联网流媒体地址对话框与跳转入口。
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app.dart';
import '../player/local_media.dart';
import '../player/stream_ca.dart';
import '../player/stream_url.dart';
import '../store/app_store.dart';
import 'widgets/apple_ui.dart';
import 'player_screen.dart';

/// 校验通过后交给播放页的播放地址（网络流地址或本地路径）。
class StreamUrlRequest {
  const StreamUrlRequest({required this.url, required this.title});

  final String url;
  final String title;
}

/// 弹出地址输入框，确认后进入直连播放页。
///
/// 不要求已经连接 PAVL 服务端：网络流由客户端本地解码，首页与已连接后的
/// 浏览页、片库页都可以调用。
Future<void> openNetworkStream(BuildContext context, AppStore store) async {
  final request = await showDialog<StreamUrlRequest>(
    context: context,
    builder: (_) => const StreamUrlDialog(),
  );
  if (request == null || !context.mounted) return;
  await playStreamUrl(
    context,
    store,
    url: request.url,
    title: request.title,
  );
}

/// 直接播放一个已保存的播放连接（网络流地址或本地路径），不再弹输入框。
///
/// 首页里保存过的播放连接走这里；地址是否合法由调用方（添加时的校验）保证。
Future<void> playStreamUrl(
  BuildContext context,
  AppStore store, {
  required String url,
  required String title,
}) async {
  final parsed = parseStreamUrl(url);
  if (!parsed.isValid) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('无法播放：${parsed.error}')),
      );
    }
    return;
  }
  if (parsed.isLocal) {
    final target = resolveLocalPlayTarget(parsed.localPath!);
    if (!target.isValid) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(target.error!)),
        );
      }
      return;
    }
    if (!context.mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PlayerScreen.local(
          store: store,
          path: target.filePath!,
          title: title.isNotEmpty ? title : streamTitleFromValue(url),
        ),
      ),
    );
    return;
  }
  // 先确保随包 CA 证书已释放；提取失败也继续，交给播放内核的系统默认证书。
  final caFile = await ensureStreamCaBundle();
  if (!context.mounted) return;
  await Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => PlayerScreen.network(
        store: store,
        url: url,
        title: title,
        caFile: caFile,
      ),
    ),
  );
}

/// 播放地址输入对话框（网络流地址或本地路径）。
class StreamUrlDialog extends StatefulWidget {
  const StreamUrlDialog({super.key});

  @override
  State<StreamUrlDialog> createState() => _StreamUrlDialogState();
}

class _StreamUrlDialogState extends State<StreamUrlDialog> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focus = FocusNode();
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _submit() {
    final result = parseStreamUrl(_controller.text);
    if (!result.isValid) {
      setState(() => _error = result.error);
      _focus.requestFocus();
      return;
    }
    if (result.isLocal) {
      final target = resolveLocalPlayTarget(result.localPath!);
      if (!target.isValid) {
        setState(() => _error = target.error);
        _focus.requestFocus();
        return;
      }
    }
    Navigator.of(context).pop(
      StreamUrlRequest(
        url: result.value,
        title: streamTitleFromValue(result.value),
      ),
    );
  }

  Future<void> _paste() async {
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      final text = data?.text?.trim() ?? '';
      if (text.isEmpty || !mounted) return;
      _controller.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
      setState(() => _error = null);
      // IconButton 在点击后自己会拿焦点，等这一帧结束再把焦点还给输入框，
      // 这样粘贴完可以直接按 Enter 播放。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focus.requestFocus();
      });
    } catch (_) {
      if (mounted) setState(() => _error = '读取剪贴板失败，请直接在输入框里粘贴');
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Row(
        children: [
          Icon(Icons.link, size: 18, color: PavlColors.accent),
          SizedBox(width: 9),
          Text('播放地址', style: PavlText.title2),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 500),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              '粘贴视频或直播流地址，或填写本机文件、文件夹路径，'
              '由播放器直接解码，不需要连接 PAVL 服务端。',
              style: TextStyle(fontSize: 12.5, color: PavlColors.textDim, height: 1.45),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _controller,
              focusNode: _focus,
              autofocus: true,
              keyboardType: TextInputType.url,
              textInputAction: TextInputAction.go,
              onSubmitted: (_) => _submit(),
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
              style: PavlText.body.copyWith(fontSize: 13.5),
              decoration: pavlInputDecoration(
                hintText: 'https://example.com/live/stream.m3u8 或 D:\\视频\\示例.mp4',
                errorText: _error,
                errorMaxLines: 3,
                prefixIcon: const Icon(Icons.public, size: 18),
                suffixIcon: IconButton(
                  tooltip: '粘贴',
                  icon: const Icon(Icons.content_paste, size: 17),
                  onPressed: _paste,
                ),
              ),
            ),
            const SizedBox(height: 10),
            const Text(
              '支持 HTTP(S) 的 HLS（m3u8）、DASH、FLV、MP4、MKV、WebM，'
              '以及 RTMP(S)、RTSP(S)；也支持本机文件/文件夹路径'
              '（文件夹按文件名顺序播放其中的视频）。有些地址需要登录或特定请求头，'
              '这类地址可能无法直接播放。',
              style: TextStyle(fontSize: 11.5, color: PavlColors.textDim, height: 1.5),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _submit,
          child: const Text('播放'),
        ),
      ],
    );
  }
}
