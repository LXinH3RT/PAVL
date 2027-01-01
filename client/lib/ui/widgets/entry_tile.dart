/// 列表里的一个条目：目录或视频。
library;

import 'package:flutter/material.dart';

import '../../api/pavl_client.dart';
import '../../app.dart';

/// 条目行。
///
/// 视频如果带有外挂字幕，会在标题下面挂一小行说明，把字幕和视频在界面上
/// 关联起来，而不是让字幕文件自己占一行。
///
/// 首页也会用它展示离线服务器缓存的内容：传入 [offlineSource] 后整行变暗，
/// 名称后面用小字注明所属源，右侧的条目数/大小与箭头换成「离线」标记。
class EntryTile extends StatelessWidget {
  const EntryTile({
    super.key,
    required this.entry,
    required this.onTap,
    this.offlineSource,
    this.reconnecting = false,
  });

  final BrowseEntry entry;
  final VoidCallback onTap;

  /// 离线服务器缓存的内容：值为所属源名称；null 表示来自在线服务器。
  final String? offlineSource;

  /// 是否正在重连这条内容所属的服务器（仅离线时有意义）。
  final bool reconnecting;

  bool get _offline => offlineSource != null;

  @override
  Widget build(BuildContext context) {
    final subtitles = entry.subtitles;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(PavlRadius.small),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: 14,
            vertical: subtitles.isEmpty ? 10 : 9,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              _icon(),
              const SizedBox(width: 12),
              Expanded(child: _titleBlock(subtitles)),
              if (_offline)
                _offlineBadge()
              else ...[
                if (entry.isDir)
                  Text(
                    '${entry.children} 项',
                    style: PavlText.subheadline.copyWith(color: PavlColors.textDim),
                  )
                else if (_readableSize(entry.size).isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: Text(
                      _readableSize(entry.size),
                      style: PavlText.subheadline.copyWith(color: PavlColors.textDim),
                    ),
                  ),
                const SizedBox(width: 6),
                Icon(
                  entry.isDir
                      ? Icons.chevron_right
                      : Icons.play_circle_outline,
                  size: 18,
                  color: PavlColors.tertiary,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  /// 离线条目右侧的标记；重连中显示进度圈与「重连中」。
  Widget _offlineBadge() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: PavlColors.fill,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (reconnecting)
            const SizedBox(
              width: 10,
              height: 10,
              child: CircularProgressIndicator(
                strokeWidth: 1.5,
                color: PavlColors.textDim,
              ),
            )
          else
            const Icon(
              Icons.circle_outlined,
              size: 9,
              color: PavlColors.textDim,
            ),
          const SizedBox(width: 5),
          Text(
            reconnecting ? '重连中' : '离线',
            style: PavlText.caption.copyWith(
              fontSize: 11,
              fontWeight: FontWeight.w400,
              color: PavlColors.textDim,
            ),
          ),
        ],
      ),
    );
  }

  Widget _titleBlock(List<BrowseSubtitle> subtitles) {
    final nameColor = _offline
        ? PavlColors.text.withValues(alpha: 0.58)
        : PavlColors.text;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text.rich(
          TextSpan(
            children: [
              TextSpan(text: entry.name),
              if (_offline)
                TextSpan(
                  text: '  $offlineSource',
                  style: PavlText.footnote.copyWith(
                    fontWeight: FontWeight.w400,
                    color: PavlColors.textDim,
                  ),
                ),
            ],
          ),
          style: PavlText.body.copyWith(
            fontSize: 14.5,
            fontWeight: FontWeight.w400,
            color: nameColor,
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        if (subtitles.isNotEmpty) ...[
          const SizedBox(height: 3),
          Row(
            children: [
              const Icon(
                Icons.subtitles_outlined,
                size: 12,
                color: PavlColors.textDim,
              ),
              const SizedBox(width: 5),
              Flexible(
                child: Text(
                  _subtitleSummary(subtitles),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: PavlText.footnote.copyWith(color: PavlColors.textDim),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }

  /// 字幕说明：匹配上就报数量，没匹配上要说明是目录里唯一一部片才挂过来的。
  static String _subtitleSummary(List<BrowseSubtitle> subtitles) {
    final matched = subtitles.where((item) => item.matched).length;
    if (matched == subtitles.length) {
      return '${subtitles.length} 条外挂字幕';
    }
    if (matched == 0) {
      return '${subtitles.length} 条同目录字幕（文件名未匹配）';
    }
    return '$matched 条已匹配，${subtitles.length - matched} 条同目录';
  }

  Widget _icon() {
    final Color folderColor = _offline
        ? Color.lerp(PavlColors.folder, PavlColors.textDim, 0.62)!
        : PavlColors.folder;
    final Color videoColor = _offline
        ? PavlColors.accent.withValues(alpha: 0.55)
        : PavlColors.accent;
    final (IconData icon, Color color) = switch (entry.kind) {
      'video' => (Icons.movie_outlined, videoColor),
      'subtitle' => (Icons.subtitles_outlined, PavlColors.textDim),
      'audio' => (Icons.audiotrack_outlined, PavlColors.textDim),
      'image' => (Icons.image_outlined, PavlColors.textDim),
      _ => entry.isDir
          ? (Icons.folder_outlined, folderColor)
          : (Icons.insert_drive_file_outlined, PavlColors.textDim),
    };
    return Icon(icon, size: 20, color: color);
  }

  /// 把字节数变成人能读的大小。
  static String _readableSize(int bytes) {
    if (bytes <= 0) return '';
    const units = ['B', 'KB', 'MB', 'GB', 'TB'];
    var size = bytes.toDouble();
    var unit = 0;
    while (size >= 1024 && unit < units.length - 1) {
      size /= 1024;
      unit++;
    }
    final text = size >= 100 ? size.toStringAsFixed(0) : size.toStringAsFixed(1);
    return '$text ${units[unit]}';
  }
}
