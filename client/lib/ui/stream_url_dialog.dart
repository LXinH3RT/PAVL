/// 互联网流媒体地址对话框与跳转入口。
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app.dart';
import '../player/stream_ca.dart';
import '../player/stream_url.dart';
import '../store/app_store.dart';
import 'player_screen.dart';

/// 校验通过后交给播放页的网络流地址。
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
  // 先确保随包 CA 证书已释放；提取失败也继续，交给播放内核的系统默认证书。
  final caFile = await ensureStreamCaBundle();
  if (!context.mounted) return;
  await Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => PlayerScreen.network(
        store: store,
        url: request.url,
        title: request.title,
        caFile: caFile,
      ),
    ),
  );
}

/// 网络流地址输入对话框。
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
    final uri = result.uri!;
    Navigator.of(context).pop(
      StreamUrlRequest(
        url: uri.toString(),
        title: streamTitleFromUrl(uri),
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
      backgroundColor: PavlColors.surface,
      titlePadding: const EdgeInsets.fromLTRB(20, 18, 16, 8),
      contentPadding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
      actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
      title: const Row(
        children: [
          Icon(Icons.link, size: 20, color: PavlColors.accent),
          SizedBox(width: 10),
          Text('播放网络地址', style: TextStyle(fontSize: 17)),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 500),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              '粘贴视频或直播流地址，由播放器直接解码，不需要连接 PAVL 服务端。',
              style: TextStyle(fontSize: 12, color: PavlColors.textDim),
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
              style: const TextStyle(fontSize: 13),
              decoration: InputDecoration(
                hintText: 'https://example.com/live/stream.m3u8',
                hintStyle: const TextStyle(
                  fontSize: 13,
                  color: PavlColors.textDim,
                ),
                errorText: _error,
                errorMaxLines: 3,
                isDense: true,
                prefixIcon: const Icon(Icons.public, size: 18),
                suffixIcon: IconButton(
                  tooltip: '粘贴',
                  icon: const Icon(Icons.content_paste, size: 17),
                  onPressed: _paste,
                ),
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 10),
            const Text(
              '支持 HTTP(S) 的 HLS（m3u8）、DASH、FLV、MP4、MKV、WebM，'
              '以及 RTMP(S)、RTSP(S)。有些地址需要登录或特定请求头，'
              '这类地址可能无法直接播放。',
              style: TextStyle(fontSize: 11, color: PavlColors.textDim, height: 1.5),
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
