/// 与服务端通信的协议层。
///
/// 这一层只认 HTTP 契约，不关心 UI。所有请求都经过 [PavlClient]，
/// 由它负责注入令牌、统一错误类型、把 JSON 转成强类型模型。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// 服务端返回的错误。
class PavlApiError implements Exception {
  PavlApiError(this.statusCode, this.code, this.message);

  final int statusCode;
  final String code;
  final String message;

  /// 令牌失效，需要重新配对。
  bool get isUnauthorized => statusCode == 401;

  @override
  String toString() => 'PavlApiError($statusCode, $code: $message)';
}

/// 网络层错误（连不上、超时）。
class PavlNetworkError implements Exception {
  PavlNetworkError(this.message, [this.cause]);

  final String message;
  final Object? cause;

  @override
  String toString() => message;
}

/// 发现到的服务器。
class DiscoveredServer {
  DiscoveredServer({
    required this.name,
    required this.host,
    required this.port,
    required this.version,
    required this.serverId,
    required this.requiresPairing,
    this.storage,
  });

  final String name;
  final String host;
  final int port;
  final String version;
  final String serverId;
  final bool requiresPairing;

  /// 服务端的存储形态：`portable` / `installed`。
  ///
  /// 老版本服务端没有这个字段，按便携处理——它们的数据确实都在用户配置
  /// 目录里跟着程序走，与便携版行为一致。
  final String? storage;

  String get baseUrl => 'http://$host:$port';

  @override
  String toString() => '$name ($baseUrl)';
}

/// 已保存的服务器连接信息。
class ServerConnection {
  ServerConnection({
    required this.serverId,
    required this.name,
    required this.host,
    required this.port,
    this.token,
    this.storage,
  });

  final String serverId;
  final String name;
  final String host;
  final int port;
  final String? token;

  /// 服务端的存储形态，来自 `/info` 的 `storage` 字段。
  ///
  /// 只在「这台服务器是怎么部署的」这一件事上有意义：安装版把播放偏好存
  /// 在服务端，便携版存客户端本地。旧服务端没有这个字段，按便携处理。
  final String? storage;

  String get baseUrl => 'http://$host:$port';

  bool get paired => token != null && token!.isNotEmpty;

  /// 界面用的说法，与 [paired] 同义。
  bool get hasToken => paired;

  /// 服务端是不是安装版（数据放用户目录、可能服务多台机器）。
  ///
  /// 未知（老服务端）一律按便携处理：那种情况下把偏好传到服务端也不会
  /// 被别的机器读到，因为旧服务端的 preference 表根本不存在。
  bool get serverStoresPrefs => storage == 'installed';

  ServerConnection copyWith({
    String? name,
    String? host,
    int? port,
    String? token,
    String? storage,
  }) =>
      ServerConnection(
        serverId: serverId,
        name: name ?? this.name,
        host: host ?? this.host,
        port: port ?? this.port,
        token: token ?? this.token,
        storage: storage ?? this.storage,
      );

  Map<String, Object?> toJson() => {
        'serverId': serverId,
        'name': name,
        'host': host,
        'port': port,
        if (token != null) 'token': token,
        if (storage != null) 'storage': storage,
      };

  static ServerConnection fromJson(Map<String, Object?> json) => ServerConnection(
        serverId: json['serverId'] as String? ?? '',
        name: json['name'] as String? ?? '未命名',
        host: json['host'] as String? ?? '',
        port: (json['port'] as num?)?.toInt() ?? 8765,
        token: json['token'] as String?,
        storage: json['storage'] as String?,
      );
}

/// 目录列表里挂在视频下面的外挂字幕。
class BrowseSubtitle {
  BrowseSubtitle({
    required this.name,
    required this.path,
    required this.size,
    this.matched = true,
  });

  final String name;
  final String path;
  final int size;

  /// 是否按文件名匹配到了这个视频。
  final bool matched;

  static BrowseSubtitle fromJson(Map<String, Object?> json) => BrowseSubtitle(
        name: json['name'] as String? ?? '',
        path: json['path'] as String? ?? '',
        size: (json['size'] as num?)?.toInt() ?? 0,
        matched: json['unmatched'] != true,
      );

  Map<String, Object?> toJson() => {
        'name': name,
        'path': path,
        'size': size,
        if (!matched) 'unmatched': true,
      };
}

/// 浏览列表中的一项。
class BrowseEntry {
  BrowseEntry({
    required this.name,
    required this.path,
    required this.isDir,
    this.size = 0,
    this.mtime = 0,
    this.kind = 'other',
    this.children = 0,
    this.subtitles = const [],
  });

  final String name;
  final String path;
  final bool isDir;
  final int size;
  final int mtime;
  final String kind;
  final int children;

  /// 属于这个视频的外挂字幕，服务端已按文件名归好。
  final List<BrowseSubtitle> subtitles;

  static BrowseEntry fromJson(Map<String, Object?> json) => BrowseEntry(
        name: json['name'] as String? ?? '',
        path: json['path'] as String? ?? '',
        isDir: json['isDir'] as bool? ?? false,
        size: (json['size'] as num?)?.toInt() ?? 0,
        mtime: (json['mtime'] as num?)?.toInt() ?? 0,
        kind: json['kind'] as String? ?? 'other',
        children: (json['children'] as num?)?.toInt() ?? 0,
        subtitles: [
          for (final item in (json['subtitles'] as List<Object?>? ?? const []))
            if (item is Map<String, Object?>) BrowseSubtitle.fromJson(item),
        ],
      );

  Map<String, Object?> toJson() => {
        'name': name,
        'path': path,
        'isDir': isDir,
        'size': size,
        'mtime': mtime,
        'kind': kind,
        'children': children,
        'subtitles': subtitles.map((e) => e.toJson()).toList(),
      };
}

/// 片库里的一个条目（与 [BrowseEntry] 的区别是不含目录信息）。
class MediaEntry {
  MediaEntry({
    required this.path,
    required this.name,
    this.size = 0,
    this.mtime = 0,
    this.kind = 'video',
    this.title = '',
    this.year,
    this.season,
    this.episode,
  });

  final String path;
  final String name;
  final int size;
  final int mtime;
  final String kind;

  /// 从文件名里解析出来的可读标题。
  final String title;
  final int? year;
  final int? season;
  final int? episode;

  static MediaEntry fromJson(Map<String, Object?> json) => MediaEntry(
        path: json['path'] as String? ?? '',
        name: json['name'] as String? ?? '',
        size: (json['size'] as num?)?.toInt() ?? 0,
        mtime: (json['mtime'] as num?)?.toInt() ?? 0,
        kind: json['kind'] as String? ?? 'video',
        title: json['title'] as String? ?? '',
        year: (json['year'] as num?)?.toInt(),
        season: (json['season'] as num?)?.toInt(),
        episode: (json['episode'] as num?)?.toInt(),
      );

  /// 显示用的标题：解析不出可读标题时退回文件名。
  String get displayTitle => title.isEmpty ? name : title;

  /// 季集标签，`S01E02` / `第 2 季第 10 集`，缺信息时为空串。
  String get episodeLabel {
    final hasSeason = season != null && season! > 0;
    final hasEpisode = episode != null && episode! > 0;
    if (!hasSeason && !hasEpisode) return '';
    final buffer = StringBuffer();
    if (hasSeason) buffer.write('第 $season 季');
    if (hasEpisode) {
      if (buffer.isNotEmpty) buffer.write(' ');
      buffer.write('第 $episode 集');
    }
    return buffer.toString();
  }
}

/// 一条刮削结果。
///
/// 字段与服务端 `scrape/store.dart` 里的记录一一对应，但这里只管显示：海报
/// 用 [posterUrl]（服务端自己的 `/api/v1/poster`），不是来源站点的地址。
class ScrapeInfo {
  ScrapeInfo({
    required this.source,
    required this.title,
    this.originalTitle,
    this.year,
    this.kind = 'unknown',
    this.posterUrl,
    this.intro,
    this.rating,
    this.ratingCount,
    this.genres = const [],
    this.countries = const [],
    this.directors = const [],
    this.actors = const [],
    this.episodeCount,
  });

  /// `douban` / `imdb` / `bilibili`。
  final String source;
  final String title;
  final String? originalTitle;
  final int? year;
  final String kind;

  /// 海报的相对地址，需要拼上服务端前缀才能请求。
  final String? posterUrl;

  final String? intro;
  final double? rating;
  final int? ratingCount;
  final List<String> genres;
  final List<String> countries;
  final List<String> directors;
  final List<String> actors;
  final int? episodeCount;

  /// 来源的中文名，界面上标一句「来自豆瓣」。
  String get sourceLabel {
    switch (source) {
      case 'douban':
        return '豆瓣';
      case 'imdb':
        return 'IMDb';
      case 'bilibili':
        return 'B站';
      default:
        return source;
    }
  }

  /// 评分与年份拼一行副标题，没有可用信息时返回空串。
  String get subtitle {
    final parts = <String>[];
    if (year != null && year! > 0) parts.add('$year');
    final score = rating;
    if (score != null && score > 0) parts.add('★ ${score.toStringAsFixed(1)}');
    if (genres.isNotEmpty) parts.add(genres.take(2).join(' / '));
    return parts.join(' · ');
  }

  static ScrapeInfo? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final title = raw['title'];
    if (title is! String || title.isEmpty) return null;
    return ScrapeInfo(
      source: raw['source'] as String? ?? '',
      title: title,
      originalTitle: raw['originalTitle'] as String?,
      year: (raw['year'] as num?)?.toInt(),
      kind: raw['kind'] as String? ?? 'unknown',
      posterUrl: raw['posterUrl'] as String?,
      intro: raw['intro'] as String?,
      rating: (raw['rating'] as num?)?.toDouble(),
      ratingCount: (raw['ratingCount'] as num?)?.toInt(),
      genres: _stringList(raw['genres']),
      countries: _stringList(raw['countries']),
      directors: _stringList(raw['directors']),
      actors: _stringList(raw['actors']),
      episodeCount: (raw['episodeCount'] as num?)?.toInt(),
    );
  }

  static List<String> _stringList(Object? raw) {
    if (raw is! List) return const [];
    return raw.whereType<String>().where((s) => s.isNotEmpty).toList();
  }
}

/// 片库里的一行。
///
/// 服务端把同一文件夹里的视频收成一行发过来，行上是文件夹名与集数，展开后
/// 才是各个文件。散放在根目录下的单个视频也占一行，此时 [isDir] 为 false、
/// [items] 只有一个元素。
class LibraryGroup {
  LibraryGroup({
    required this.kind,
    required this.path,
    required this.name,
    this.root = '',
    this.count = 0,
    List<MediaEntry> items = const [],
    this.scrape,
  }) : items = List<MediaEntry>.unmodifiable(items);

  /// `dir` 或 `video`。
  final String kind;

  /// 文件夹的相对路径（`根名/一层/二层`），或视频的 `path`。
  final String path;

  /// 文件夹显示名（最多两段目录名，用 ` / ` 连接），或视频标题。
  final String name;

  /// 所属共享根目录的展示名。
  final String root;

  /// 视频条数，文件夹行就是行上显示的集数。
  final int count;

  /// 这一行的视频，按路径排好序。
  final List<MediaEntry> items;

  /// 刮削到的影片信息，没刮过或客户端关掉了刮削时为 null。
  final ScrapeInfo? scrape;

  bool get isDir => kind == 'dir';

  static LibraryGroup fromJson(Map<String, Object?> json) {
    // 新版服务端把行包成 `{kind, path, name, root, count, items}`；旧版
    // （0.2.2 及更早）的 `/library` 直接返回扁平的视频条目，每个条目自己带
    // `path/name/title/size/kind/...`，没有 `items` 字段。
    //
    // 不能只改 `kind` 的默认值：旧条目里的 `kind` 是文件类型
    // （`video`/`audio`），且没有子项。旧写法按分组形状去解析时 `items`
    // 恒为空，片库列表见到「不是文件夹但也没有子项」会退回文件夹行，于是
    // 每个视频都成了「0 个视频」的文件夹、点开也播不了。按是否带嵌套
    // `items` 区分两种形状最稳。
    final raw = json['items'];
    if (raw is List) {
      final items = [
        for (final item in raw)
          if (item is Map<String, Object?>) MediaEntry.fromJson(item),
      ];
      return LibraryGroup(
        kind: json['kind'] as String? ?? 'video',
        path: json['path'] as String? ?? '',
        name: json['name'] as String? ?? '',
        root: json['root'] as String? ?? '',
        count: (json['count'] as num?)?.toInt() ?? items.length,
        items: items,
        scrape: ScrapeInfo.fromJson(json['scrape']),
      );
    }
    // 旧版的一条视频直接当一行。
    final entry = MediaEntry.fromJson(json);
    return LibraryGroup(
      kind: 'video',
      path: entry.path,
      name: entry.displayTitle,
      root: json['root'] as String? ?? '',
      count: 1,
      items: [entry],
      scrape: ScrapeInfo.fromJson(json['scrape']),
    );
  }
}

/// 片库的一页。
///
/// 除了当前页的行，还带总数与是否还有下一页——分页控件要靠这两个字段决定
/// 按钮可用状态，只靠「这一页拿满了 60 条」来推断会在整页刚好够数时多翻一次
/// 空页。
///
/// [total] 是行数（文件夹算一行），[videoTotal] 是视频总数，两者不同。
class LibraryPage {
  LibraryPage({
    required this.items,
    required this.total,
    required this.page,
    required this.pageSize,
    required this.hasMore,
    this.videoTotal = 0,
  });

  final List<LibraryGroup> items;
  final int total;
  final int videoTotal;
  final int page;
  final int pageSize;
  final bool hasMore;

  /// 本页里第一个视频，用来在测试或预览里挑一个能播的条目。
  MediaEntry? get firstVideo {
    for (final group in items) {
      if (group.items.isNotEmpty) return group.items.first;
    }
    return null;
  }

  static LibraryPage fromJson(Map<String, Object?> json) {
    final raw = json['items'] as List<Object?>? ?? const [];
    final items = <LibraryGroup>[];
    var legacyItems = 0;
    for (final item in raw) {
      if (item is! Map<String, Object?>) continue;
      // 旧版服务端（≤ 0.2.2）的每一行是一个视频本身，没有嵌套的 `items`。
      if (item['items'] is! List) legacyItems++;
      items.add(LibraryGroup.fromJson(item));
    }
    final total = (json['total'] as num?)?.toInt() ?? 0;
    final reportedVideoTotal = (json['videoTotal'] as num?)?.toInt();
    final int videoTotal;
    if (reportedVideoTotal != null) {
      // 新版服务端直接给真实视频总数，正常走这里。
      videoTotal = reportedVideoTotal >= legacyItems
          ? reportedVideoTotal
          : legacyItems;
    } else if (legacyItems > 0) {
      // 旧版服务端的 `total` 就是全库视频条数（还没有文件夹收拢这一层）；
      // 本页可能混有新版分组，所以至少不小于本页视频数。
      videoTotal = total >= legacyItems ? total : legacyItems;
    } else {
      // 有新版形状但没有 `videoTotal`：用分组自带的条目数兜底。
      videoTotal = items.fold<int>(0, (sum, g) => sum + g.items.length);
    }
    return LibraryPage(
      items: items,
      total: total,
      videoTotal: videoTotal,
      page: (json['page'] as num?)?.toInt() ?? 1,
      pageSize: (json['pageSize'] as num?)?.toInt() ?? 60,
      hasMore: json['hasMore'] as bool? ?? false,
    );
  }

  static final LibraryPage empty = LibraryPage(
    items: const [],
    total: 0,
    page: 1,
    pageSize: 60,
    hasMore: false,
  );
}

/// 服务端的刮削配置。
class ScrapeConfig {
  ScrapeConfig({
    required this.enabled,
    required this.autoMatch,
    this.sources = const [],
    this.availableSources = const [],
    this.recordCount = 0,
    this.running = false,
  });

  /// 服务端是否开着刮削。
  final bool enabled;

  /// 是否自动匹配。
  final bool autoMatch;

  /// 参与刮削的来源 id。
  final List<String> sources;

  /// 服务端支持的来源，界面上给勾选项用。
  final List<ScrapeSourceOption> availableSources;

  /// 已刮到的条数。
  final int recordCount;

  /// 是否正在后台跑批量匹配。
  final bool running;

  static ScrapeConfig fromJson(Map<String, Object?> json) {
    final rawSources = json['sources'];
    final sources = <String>[];
    if (rawSources is List) {
      for (final item in rawSources) {
        // GET 与 POST 的 sources 形状不同：GET 给的是 [{id,label}]，POST 回的
        // 是 ['douban', ...]。两种都认，省得调用方分辨。
        if (item is String) {
          sources.add(item);
        } else if (item is Map && item['id'] is String) {
          sources.add(item['id']! as String);
        }
      }
    }
    final available = <ScrapeSourceOption>[];
    if (rawSources is List) {
      for (final item in rawSources) {
        if (item is Map && item['id'] is String) {
          available.add(ScrapeSourceOption(
            id: item['id']! as String,
            label: item['label'] as String? ?? item['id']! as String,
          ));
        }
      }
    }
    return ScrapeConfig(
      enabled: json['enabled'] as bool? ?? false,
      autoMatch: json['autoMatch'] as bool? ?? false,
      sources: sources,
      availableSources: available,
      recordCount: (json['recordCount'] as num?)?.toInt() ?? 0,
      running: json['running'] as bool? ?? false,
    );
  }
}

/// 一个可选的来源。
class ScrapeSourceOption {
  const ScrapeSourceOption({required this.id, required this.label});

  final String id;
  final String label;
}

/// 搜索出来的一个候选。
class ScrapeMatch {
  ScrapeMatch({
    required this.candidate,
    required this.score,
    required this.strong,
    required this.query,
  });

  /// 原始 JSON，手动采纳时原样送回服务端。
  final Map<String, Object?> candidate;

  final int score;

  /// 是否够格自动采纳。
  final bool strong;

  final String query;

  String get source => candidate['source'] as String? ?? '';
  String get title => candidate['title'] as String? ?? '';
  String? get originalTitle => candidate['originalTitle'] as String?;
  int? get year => (candidate['year'] as num?)?.toInt();
  String? get hint => candidate['hint'] as String?;
  double? get rating => (candidate['rating'] as num?)?.toDouble();
  String? get poster => candidate['poster'] as String?;

  String get sourceLabel {
    switch (source) {
      case 'douban':
        return '豆瓣';
      case 'imdb':
        return 'IMDb';
      case 'bilibili':
        return 'B站';
      default:
        return source;
    }
  }

  /// 副标题：年份与来源。
  String get subtitle {
    final parts = <String>[];
    if (year != null && year! > 0) parts.add('$year');
    parts.add(sourceLabel);
    final extra = hint;
    if (extra != null && extra.isNotEmpty) parts.add(extra);
    return parts.join(' · ');
  }

  static ScrapeMatch fromJson(Map<String, Object?> json) => ScrapeMatch(
        candidate: json,
        score: (json['score'] as num?)?.toInt() ?? 0,
        strong: json['strong'] as bool? ?? false,
        query: json['query'] as String? ?? '',
      );
}

/// 关键词搜索的结果。
class ScrapeSearchResult {
  ScrapeSearchResult({
    required this.matches,
    this.failures = const {},
    this.disabled = false,
  });

  final List<ScrapeMatch> matches;

  /// 哪个来源失败了、为什么。
  final Map<String, String> failures;

  /// 服务端关掉了刮削。
  final bool disabled;

  static ScrapeSearchResult fromJson(Map<String, Object?> json) {
    final raw = json['items'] as List<Object?>? ?? const [];
    final failures = <String, String>{};
    final rawFailures = json['failures'];
    if (rawFailures is Map) {
      rawFailures.forEach((key, value) {
        if (key is String && value is String) failures[key] = value;
      });
    }
    return ScrapeSearchResult(
      matches: [
        for (final item in raw)
          if (item is Map<String, Object?>) ScrapeMatch.fromJson(item),
      ],
      failures: failures,
      disabled: json['disabled'] as bool? ?? false,
    );
  }
}

/// 一部片的音轨字幕偏好。
///
/// 除了轨道 id，还记下语言和标题：同一部剧的第二集，音轨 id 常常和第一集
/// 对不上（容器里轨序变了、或者多了一条评论音轨），只按 id 匹配就会发现
/// 「记住的选择没生效」。语言是更稳的线索，标题用来区分同语言的多条轨。
///
/// 键名两套：本地 `client.json` 用 `audioId`/`subtitleId`，服务端
/// `prefs.json` 用 `audio`/`subtitle`。序列化方法分开，读的时候各走各的，
/// 免得以后有人改了一边忘了另一边。
class TrackPreference {
  TrackPreference({
    this.audioId,
    this.subtitleId,
    this.subtitlePath,
    this.audioLang,
    this.subtitleLang,
    this.audioTitle,
    this.subtitleTitle,
  });

  /// 音轨 id，null 表示跟随文件默认。
  final String? audioId;

  /// 内嵌字幕轨 id，'no' 表示关闭。
  final String? subtitleId;

  /// 外挂字幕的服务器路径，优先于 [subtitleId]。
  final String? subtitlePath;

  /// 选中音轨的语言标签（ISO 639 或播放器给的原文）。
  final String? audioLang;

  /// 选中字幕轨的语言标签。
  final String? subtitleLang;

  /// 选中音轨的标题，用来在同语言的多条轨之间区分。
  final String? audioTitle;

  /// 选中字幕轨的标题。
  final String? subtitleTitle;

  bool get isEmpty =>
      audioId == null &&
      subtitleId == null &&
      subtitlePath == null &&
      audioLang == null &&
      audioTitle == null &&
      subtitleLang == null &&
      subtitleTitle == null;

  /// 写本地 `client.json`。
  Map<String, Object?> toJson() => {
        if (audioId != null) 'audioId': audioId,
        if (subtitleId != null) 'subtitleId': subtitleId,
        if (subtitlePath != null) 'subtitlePath': subtitlePath,
        if (audioLang != null) 'audioLang': audioLang,
        if (audioTitle != null) 'audioTitle': audioTitle,
        if (subtitleLang != null) 'subtitleLang': subtitleLang,
        if (subtitleTitle != null) 'subtitleTitle': subtitleTitle,
      };

  /// 读本地 `client.json`。
  static TrackPreference fromJson(Map<String, Object?> json) => TrackPreference(
        audioId: json['audioId'] as String?,
        subtitleId: json['subtitleId'] as String?,
        subtitlePath: json['subtitlePath'] as String?,
        audioLang: json['audioLang'] as String?,
        audioTitle: json['audioTitle'] as String?,
        subtitleLang: json['subtitleLang'] as String?,
        subtitleTitle: json['subtitleTitle'] as String?,
      );

  /// 读服务端 `/api/v1/prefs/tracks` 返回的一条。
  static TrackPreference fromServerJson(Map<Object?, Object?> json) =>
      TrackPreference(
        audioId: json['audio'] as String?,
        subtitleId: json['subtitle'] as String?,
        subtitlePath: json['subtitlePath'] as String?,
        audioLang: json['audioLang'] as String?,
        audioTitle: json['audioTitle'] as String?,
        subtitleLang: json['subtitleLang'] as String?,
        subtitleTitle: json['subtitleTitle'] as String?,
      );
}

/// 一条播放进度。
class ProgressRecord {
  ProgressRecord({
    required this.position,
    required this.duration,
    this.finished = false,
    this.updatedAt = 0,
    this.deviceName = '',
  });

  /// 秒。
  final double position;

  /// 秒。
  final double duration;
  final bool finished;
  final int updatedAt;

  /// 写这条记录的设备名；服务端未记录时为空串。
  final String deviceName;

  /// 已看比例，0–1。
  double get ratio {
    if (duration <= 0) return 0;
    return (position / duration).clamp(0.0, 1.0);
  }

  /// 是否值得问一句「要不要接着看」。
  ///
  /// 刚开始看（前 5 秒）、已经看完、或者已经看到 90% 以上都不问。剩个尾
  /// 巴的时候多半是在等片尾字幕，问「接着看」只会妨碍从头重看，所以按看
  /// 完了对待。
  bool get worthResuming => !finished && position > 5 && ratio < 0.9;

  static ProgressRecord? fromJson(Object? json) {
    if (json is! Map<String, Object?>) return null;
    return ProgressRecord(
      position: (json['position'] as num?)?.toDouble() ?? 0,
      duration: (json['duration'] as num?)?.toDouble() ?? 0,
      finished: json['finished'] as bool? ?? false,
      updatedAt: (json['updatedAt'] as num?)?.toInt() ?? 0,
      deviceName: json['deviceName'] as String? ?? '',
    );
  }
}

/// 最近播放列表里的一条。
///
/// 服务端只存了进度（路径、位置、时长、更新时间），没有标题与文件名，所以
/// 界面上要显示可读名称时得自己从路径里截——这里提供 [displayName] 做这件事，
/// 免得到处重复写字符串处理。
class RecentEntry {
  RecentEntry({
    required this.path,
    required this.position,
    required this.duration,
    this.finished = false,
    this.updatedAt = 0,
    this.deviceName = '',
  });

  final String path;
  final double position;
  final double duration;
  final bool finished;
  final int updatedAt;
  final String deviceName;

  /// 已看比例，0–1。
  double get ratio {
    if (duration <= 0) return 0;
    return (position / duration).clamp(0.0, 1.0);
  }

  /// 路径末段。`电影/某片.mkv` → `某片.mkv`。
  String get displayName {
    final idx = path.lastIndexOf('/');
    return idx < 0 ? path : path.substring(idx + 1);
  }

  /// 上一级目录，用于在最近列表里补充位置信息。
  String get parentPath {
    final idx = path.lastIndexOf('/');
    return idx < 0 ? '' : path.substring(0, idx);
  }

  static RecentEntry fromJson(Map<String, Object?> json) => RecentEntry(
        path: json['path'] as String? ?? '',
        position: (json['position'] as num?)?.toDouble() ?? 0,
        duration: (json['duration'] as num?)?.toDouble() ?? 0,
        finished: json['finished'] as bool? ?? false,
        updatedAt: (json['updatedAt'] as num?)?.toInt() ?? 0,
        deviceName: json['deviceName'] as String? ?? '',
      );
}

/// 与某个视频关联的外挂字幕。
class SidecarSubtitle {  SidecarSubtitle({
    required this.name,
    required this.path,
    this.size = 0,
    this.matched = true,
  });

  final String name;
  final String path;
  final int size;

  /// 是否按文件名匹配到了这个视频。
  final bool matched;

  /// 服务端虽归到了这个视频名下，但文件名对不上（目录里只有一部片时的兜底）。
  bool get sibling => !matched;

  static SidecarSubtitle fromJson(Map<String, Object?> json) => SidecarSubtitle(
        name: json['name'] as String? ?? '',
        path: json['path'] as String? ?? '',
        size: (json['size'] as num?)?.toInt() ?? 0,
        matched: (json['match'] as String? ?? 'exact') != 'none',
      );
}

/// 播放一个视频之前需要知道的全部信息。
class MediaDetail {
  MediaDetail({
    required this.path,
    required this.name,
    this.size = 0,
    this.mtime = 0,
    this.title = '',
    this.year,
    this.season,
    this.episode,
    this.meta,
    this.progress,
    this.subtitles = const [],
  });

  final String path;
  final String name;
  final int size;
  final int mtime;
  final String title;
  final int? year;
  final int? season;
  final int? episode;

  /// 客户端历史上回写过的媒体信息，可能为空。
  final Map<String, Object?>? meta;

  /// 服务端记的最近一次播放进度（顶层口径，可能来自别的设备）。
  final ProgressRecord? progress;

  /// 同目录下的外挂字幕。
  final List<SidecarSubtitle> subtitles;

  static MediaDetail fromJson(Map<String, Object?> json) => MediaDetail(
        path: json['path'] as String? ?? '',
        name: json['name'] as String? ?? '',
        size: (json['size'] as num?)?.toInt() ?? 0,
        mtime: (json['mtime'] as num?)?.toInt() ?? 0,
        title: json['title'] as String? ?? '',
        year: (json['year'] as num?)?.toInt(),
        season: (json['season'] as num?)?.toInt(),
        episode: (json['episode'] as num?)?.toInt(),
        meta: json['meta'] is Map<String, Object?>
            ? json['meta'] as Map<String, Object?>
            : null,
        progress: ProgressRecord.fromJson(json['progress']),
        subtitles: [
          for (final item in (json['subtitles'] as List<Object?>? ?? const []))
            if (item is Map<String, Object?>) SidecarSubtitle.fromJson(item),
        ],
      );
}

/// 与服务端通信的客户端。
///
/// 除了 [pair]，所有请求都会带上 [ServerConnection.token]。
class PavlClient {
  PavlClient({
    required this.connection,
    HttpClient? httpClient,
    this.deviceId,
  }) : _http = httpClient ?? HttpClient() {
    _http.connectionTimeout = const Duration(seconds: 6);
  }

  final ServerConnection connection;

  /// 本机设备 id，随请求头发给服务端。
  ///
  /// 服务端优先用令牌反查设备；没设 PIN 时免鉴权，只能靠这个头认机器，
  /// 否则「哪台机器对哪部片选了什么轨」无从区分。
  final String? deviceId;

  final HttpClient _http;

  /// 播放器要用的请求头（libmpv 只认 URL 和请求头）。
  Map<String, String> get mediaHeaders {
    final token = connection.token;
    if (token == null || token.isEmpty) return const {};
    return {'Authorization': 'Bearer $token'};
  }

  /// 视频流地址。
  Uri streamUri(String path) => Uri.parse('${connection.baseUrl}/api/v1/stream')
      .replace(queryParameters: {'path': path});

  /// 外挂字幕地址。
  ///
  /// libmpv 加载外挂字幕时只拿得到一个 URL，带不了请求头，所以令牌
  /// 放在查询参数里由服务端认。
  Uri subtitleUri(String path) {
    final token = connection.token;
    return Uri.parse('${connection.baseUrl}/api/v1/subtitle').replace(
      queryParameters: {
        'path': path,
        if (token != null && token.isNotEmpty) 'token': token,
      },
    );
  }

  /// 服务器基本信息，不需要配对。
  Future<Map<String, Object?>> info() async =>
      _getJson('/api/v1/info', auth: false);

  /// 校验当前令牌是否仍被服务端接受（用于关于页显示配对是否失效）。
  ///
  /// 用需要鉴权的 `GET /api/v1/devices` 轻量探测：401 视为令牌失效；
  /// 网络错误等其它异常原样抛出，由调用方按离线处理。
  Future<bool> checkAuthorization() async {
    try {
      await _getJson('/api/v1/devices');
      return true;
    } on PavlApiError catch (error) {
      if (error.isUnauthorized) return false;
      rethrow;
    }
  }

  /// 用 PIN 换一个长期令牌。
  ///
  /// [platform] 必填而不是给默认值：客户端要同时跑在 Windows 与 macOS 上，
  /// 留一个 `'windows'` 的默认值，漏传时服务端设备列表里就会把 Mac 显示成
  /// Windows，而且这种错误不会报错，只能靠人看。调用方一律传
  /// `platformTag`（见 `util/platform_support.dart`）。
  Future<String> pair({
    required String pin,
    required String deviceId,
    required String deviceName,
    required String platform,
  }) async {
    final json = await _postJson('/api/v1/pair', {
      'pin': pin,
      'deviceId': deviceId,
      'deviceName': deviceName,
      'platform': platform,
    }, auth: false);
    final token = json['token'] as String?;
    if (token == null || token.isEmpty) {
      throw PavlApiError(200, 'no_token', '服务端没有返回令牌');
    }
    return token;
  }

  /// 列一层目录。
  Future<List<BrowseEntry>> browse(String path) async {
    final json = await _getJson('/api/v1/browse', query: {'path': path});
    final items = json['entries'] as List<Object?>? ?? const [];
    return [
      for (final item in items)
        if (item is Map<String, Object?>) BrowseEntry.fromJson(item),
    ];
  }

  /// 片库分页列表。
  ///
  /// 顺序由服务端决定（按标题的自然序，汉字按拼音），客户端不再重排：分页
  /// 是把全库切片之后再发过来的，客户端若只对当前页排序，跨页的顺序就会乱。
  Future<LibraryPage> library({
    int page = 1,
    int pageSize = 60,
    String? query,
    String? kind,
  }) async {
    final json = await _getJson('/api/v1/library', query: {
      'page': '$page',
      'pageSize': '$pageSize',
      if (query != null && query.isNotEmpty) 'q': query,
      if (kind != null && kind.isNotEmpty) 'kind': kind,
    });
    return LibraryPage.fromJson(json);
  }

  /// 单个视频的详情（含外挂字幕与最近进度）。
  Future<MediaDetail> media(String path) async {
    final json = await _getJson('/api/v1/media', query: {'path': path});
    return MediaDetail.fromJson(json);
  }

  /// 读进度；带 [deviceId] 时只读这台设备的记录。
  Future<ProgressRecord?> getProgress(String path, {String? deviceId}) async {
    final json = await _getJson('/api/v1/progress', query: {
      'path': path,
      if (deviceId != null && deviceId.isNotEmpty) 'device': deviceId,
    });
    return ProgressRecord.fromJson(json['progress']);
  }

  /// 写进度。
  Future<void> putProgress({
    required String path,
    required double position,
    required double duration,
    bool finished = false,
  }) async {
    await _postJson('/api/v1/progress', {
      'path': path,
      'position': position,
      'duration': duration,
      'finished': finished,
    });
  }

  /// 回写媒体信息（服务端不装 ffprobe，只能由客户端提供）。
  Future<void> putMeta(String path, Map<String, Object?> meta) async {
    await _postJson('/api/v1/media/meta', {'path': path, ...meta});
  }

  /// 读这台机器在这个服务端上的全部播放偏好，键是影片相对路径。
  ///
  /// 只对安装版服务端调用；便携版由客户端自己存本地。
  Future<Map<String, TrackPreference>> allTrackPrefs() async {
    final json = await _getJson('/api/v1/prefs/tracks');
    final raw = json['prefs'];
    final result = <String, TrackPreference>{};
    if (raw is Map) {
      raw.forEach((key, value) {
        if (key is String && value is Map) {
          result[key] = TrackPreference.fromServerJson(value);
        }
      });
    }
    return result;
  }

  /// 写一部片的播放偏好到服务端。
  ///
  /// 只发非空字段，空值不发：服务端把「不发」当作保留原值，把「发 null/空串」
  /// 当作删除该字段。所以取消外挂字幕要发空串，而不是干脆不发。
  Future<void> putTrackPrefs(String path, TrackPreference pref) async {
    await _postJson('/api/v1/prefs/tracks', {
      'path': path,
      'audio': pref.audioId,
      'subtitle': pref.subtitleId,
      'subtitlePath': pref.subtitlePath ?? '',
      if (pref.audioLang != null) 'audioLang': pref.audioLang,
      if (pref.audioTitle != null) 'audioTitle': pref.audioTitle,
      if (pref.subtitleLang != null) 'subtitleLang': pref.subtitleLang,
      if (pref.subtitleTitle != null) 'subtitleTitle': pref.subtitleTitle,
    });
  }

  /// 清掉这台机器在这个服务端上的全部偏好，返回删掉的条目数。
  Future<int> clearTrackPrefs() async {
    final json = await _send('DELETE', '/api/v1/prefs/tracks');
    return (json['removed'] as num?)?.toInt() ?? 0;
  }

  /// 最近播放列表。
  ///
  /// 服务端按最后更新时间倒序返回，每条形如
  /// `{path, position, duration, finished, updatedAt, deviceName?}`。
  Future<List<RecentEntry>> recent({int limit = 20}) async {
    final json = await _getJson('/api/v1/recent', query: {'limit': '$limit'});
    final items = json['items'] as List<Object?>? ?? const [];
    return [
      for (final item in items)
        if (item is Map<String, Object?>) RecentEntry.fromJson(item),
    ];
  }

  /// 让服务端丢掉目录缓存并重新扫描，返回扫到的视频总数。
  ///
  /// 服务端有两层缓存：目录项列表，以及「这棵子树里到底有没有媒体」的探测
  /// 结果（五分钟）。后者决定空目录要不要出现在列表里，所以刚加进共享列表
  /// 的文件夹，或者刚往里拷了影片的目录，都要等缓存过期才会冒出来。只重新
  /// 拉一次列表解决不了这个问题——那只是把同一份缓存的结论再读一遍，必须
  /// 显式让服务端作废缓存。
  Future<int> refresh() async {
    final json = await _postJson('/api/v1/refresh', const {});
    return (json['count'] as num?)?.toInt() ?? 0;
  }

  // ---------------------------------------------------------------- 刮削

  /// 读服务端的刮削配置。
  Future<ScrapeConfig> scrapeConfig() async {
    final json = await _getJson('/api/v1/scrape/settings');
    return ScrapeConfig.fromJson(json);
  }

  /// 改服务端的刮削配置。只传要改的字段。
  Future<ScrapeConfig> updateScrapeConfig({
    bool? enabled,
    bool? autoMatch,
    List<String>? sources,
  }) async {
    final json = await _postJson('/api/v1/scrape/settings', {
      if (enabled != null) 'enabled': enabled,
      if (autoMatch != null) 'autoMatch': autoMatch,
      if (sources != null) 'sources': sources,
    });
    return ScrapeConfig.fromJson(json);
  }

  /// 按关键词在所有启用的来源里找候选。
  Future<ScrapeSearchResult> scrapeSearch(
    String keyword, {
    String? kind,
    int? year,
    String? source,
  }) async {
    final json = await _getJson('/api/v1/scrape/search', query: {
      'q': keyword,
      if (kind != null) 'kind': kind,
      if (year != null) 'year': '$year',
      if (source != null) 'source': source,
    });
    return ScrapeSearchResult.fromJson(json);
  }

  /// 把选中的候选套到一组路径上。
  ///
  /// [candidate] 是从 [scrapeSearch] 拿到的原始 JSON，原样送回服务端——服务端
  /// 只认其中的 source/id/title，其余字段它自己会重新抓，避免客户端伪造。
  Future<ScrapeInfo?> scrapeApply({
    required List<String> paths,
    required Map<String, Object?> candidate,
    String query = '',
    int score = 0,
  }) async {
    final json = await _postJson('/api/v1/scrape/apply', {
      'paths': paths,
      'candidate': candidate,
      'query': query,
      'score': score,
    });
    return ScrapeInfo.fromJson(json['record']);
  }

  /// 让服务端对整库（或指定路径）批量自动匹配。
  ///
  /// 服务端立刻返回，真正的匹配在后台跑；[paths] 为空表示全库。
  Future<int> scrapeAuto({List<String> paths = const []}) async {
    final json = await _postJson('/api/v1/scrape/auto', {
      'paths': paths,
    });
    return (json['folders'] as num?)?.toInt() ?? 0;
  }

  /// 清空服务端刮到的全部结果。
  Future<void> scrapeClear() async {
    await _postJson('/api/v1/scrape/clear', const {});
  }

  /// 把 [ScrapeInfo.posterUrl] 拼成可以直接请求的绝对地址。
  ///
  /// 服务端发的是 `/api/v1/poster?name=xxx` 这种相对路径，客户端要带令牌才能
  /// 取到图，所以这里顺手把令牌也拼进查询参数——[Image.network] 加不了请求头。
  String? posterUri(ScrapeInfo? info) {
    final relative = info?.posterUrl;
    if (relative == null || relative.isEmpty) return null;
    final token = connection.token;
    if (token == null || token.isEmpty) return '${connection.baseUrl}$relative';
    return '${connection.baseUrl}$relative&token=$token';
  }

  void close() => _http.close(force: true);

  // ---------------------------------------------------------------- 内部

  Future<Map<String, Object?>> _getJson(
    String path, {
    Map<String, String>? query,
    bool auth = true,
  }) =>
      _send('GET', path, query: query, auth: auth);

  Future<Map<String, Object?>> _postJson(
    String path,
    Map<String, Object?> body, {
    bool auth = true,
  }) =>
      _send('POST', path, body: body, auth: auth);

  Future<Map<String, Object?>> _send(
    String method,
    String path, {
    Map<String, String>? query,
    Map<String, Object?>? body,
    bool auth = true,
  }) async {
    final uri = Uri.parse('${connection.baseUrl}$path')
        .replace(queryParameters: query == null || query.isEmpty ? null : query);

    final HttpClientRequest request;
    try {
      request = await _http.openUrl(method, uri);
    } on SocketException catch (error) {
      throw PavlNetworkError('连不上服务器 ${connection.host}:${connection.port}', error);
    } on HttpException catch (error) {
      throw PavlNetworkError('请求失败：${error.message}', error);
    }

    final token = connection.token;
    if (auth && token != null && token.isNotEmpty) {
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
    }
    // 服务端优先用令牌反查设备；没设 PIN 时免鉴权，只能靠这个头认机器。
    // 两种情况下都带上，省得服务端为「有没有令牌」写两套分支。
    final id = deviceId;
    if (id != null && id.isNotEmpty) {
      request.headers.set('X-PAVL-Device', id);
    }
    if (body != null) {
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode(body));
    }

    final HttpClientResponse response;
    try {
      response = await request.close();
    } on SocketException catch (error) {
      throw PavlNetworkError('连接被中断', error);
    } on HttpException catch (error) {
      throw PavlNetworkError('请求失败：${error.message}', error);
    }

    final text = await response.transform(utf8.decoder).join();
    Object? decoded;
    if (text.isNotEmpty) {
      try {
        decoded = jsonDecode(text);
      } on FormatException {
        decoded = null;
      }
    }

    if (response.statusCode >= 400) {
      final map = decoded is Map<String, Object?> ? decoded : const <String, Object?>{};
      throw PavlApiError(
        response.statusCode,
        map['error'] as String? ?? 'http_${response.statusCode}',
        map['message'] as String? ?? '请求失败（HTTP ${response.statusCode}）',
      );
    }

    if (decoded is Map<String, Object?>) return decoded;
    return <String, Object?>{};
  }
}
