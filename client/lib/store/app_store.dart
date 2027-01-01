/// 本地持久化：服务器列表、播放连接、设备身份、每部片的音轨字幕偏好。
///
/// 用 JSON 文件存，不引第三方依赖。位置优先取可执行文件同级的
/// `PAVL-data/`（便携），该目录不可写时才退回系统的应用数据目录。
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../api/pavl_client.dart';
import '../player/stream_url.dart' show streamTitleFromValue;

// 偏好的进出都要经过协议层和服务端，模型统一放在那里。这里再导出一次，
// 免得所有用到 [TrackPreference] 的界面文件都要多写一行 import。
export '../api/pavl_client.dart' show TrackPreference;

/// 保存下来的播放连接（互联网流地址或本地文件/文件夹路径）。
///
/// 只存标题、地址和最近打开时间，不保存播放进度：网络流由客户端直接解码，
/// 不经过 PAVL 服务端。
class StreamSource {
  StreamSource({
    required this.id,
    required this.title,
    required this.url,
    this.lastOpenedAt = 0,
  });

  final String id;
  final String title;
  final String url;

  /// 最近一次播放的毫秒时间戳，0 表示还没播放过。
  int lastOpenedAt;

  Map<String, Object?> toJson() => {
        'id': id,
        'title': title,
        'url': url,
        if (lastOpenedAt > 0) 'lastOpenedAt': lastOpenedAt,
      };

  static StreamSource fromJson(Map<String, Object?> json) {
    final url = json['url'] as String? ?? '';
    final title = json['title'] as String?;
    return StreamSource(
      id: json['id'] as String? ?? '',
      title: title ?? (url.isEmpty ? '网络流' : streamTitleFromValue(url)),
      url: url,
      lastOpenedAt: (json['lastOpenedAt'] as num?)?.toInt() ?? 0,
    );
  }
}

/// 便携目录名：放在可执行文件旁边，整个文件夹拷走就能带着配对状态。
///
/// 不能叫 `data`：Flutter 自己的资源目录就叫 `data`（app.so、flutter_assets
/// 都在里面），混在一起容易被清理工具误删。
const String portableDirName = 'PAVL-data';

Directory? _resolvedDataDir;

/// 应用数据目录。
///
/// 优先用可执行文件同级的 `PAVL-data/`：便携版整包复制后配对状态、播放进度
/// 偏好、日志都跟着走，也不会因为用户配置目录不可写而失败。该目录建不出来
/// （装到只读位置、exe 放在 Program Files 下但没有权限）时，退回系统配置目录。
///
/// macOS 例外：`.app` 是被代码签名封存的目录，往里写会破坏签名，而且用户通常
/// 把应用放在 `/Applications`（普通用户无写权限）。因此 macOS 直接用标准的
/// `~/Library/Application Support/PAVL`。
///
/// 环境变量 `PAVL_DATA_DIR` 可覆盖以上全部规则，用于并行跑多个测试实例时
/// 隔离各自的数据目录。
Directory appDataDir() {
  final cached = _resolvedDataDir;
  if (cached != null) return cached;

  final override = Platform.environment['PAVL_DATA_DIR'];
  if (override != null && override.isNotEmpty) {
    final dir = Directory(override);
    if (_ensureWritable(dir)) {
      _resolvedDataDir = dir;
      return dir;
    }
  }

  if (!Platform.isMacOS) {
    final portable = Directory(
      '${File(Platform.resolvedExecutable).parent.path}'
      '${Platform.pathSeparator}$portableDirName',
    );
    if (_ensureWritable(portable)) {
      _resolvedDataDir = portable;
      return portable;
    }
  }

  final legacy = legacyDataDir();
  try {
    legacy.createSync(recursive: true);
    _resolvedDataDir = legacy;
    return legacy;
  } catch (_) {
    // 连系统配置目录都建不出来时只能退回临时目录，至少不让启动崩掉。
    _resolvedDataDir = Directory.systemTemp;
    return _resolvedDataDir!;
  }
}

/// 旧版本的配置目录（%APPDATA%\PAVL 等）。
///
/// 只用于把老用户的 client.json 迁移到便携目录，不再作为主存储位置。
Directory legacyDataDir() {
  final env = Platform.environment;
  final String base;
  if (Platform.isWindows) {
    base = env['APPDATA'] ?? env['LOCALAPPDATA'] ?? '.';
  } else if (Platform.isMacOS) {
    base = '${env['HOME'] ?? '.'}/Library/Application Support';
  } else {
    base = env['XDG_CONFIG_HOME'] ?? '${env['HOME'] ?? '.'}/.config';
  }
  return Directory('$base${Platform.pathSeparator}PAVL');
}

/// 临时文件目录。
///
/// 不直接用 [Directory.systemTemp]：某些机器上 TEMP/TMP 没配好，Windows 会
/// 回退到 C:\WINDOWS\TEMP，普通用户写不进去。播放内核会在这个目录里建播放
/// 列表与字幕临时文件，写不进去就等于任何片都打不开。
Directory appTempDir() {
  final dir =
      Directory('${appDataDir().path}${Platform.pathSeparator}temp');
  try {
    dir.createSync(recursive: true);
  } catch (_) {
    // 建不出来时也返回路径，调用方自己去处理失败。
  }
  return dir;
}

bool _ensureWritable(Directory dir) {
  try {
    dir.createSync(recursive: true);
    final probe = File('${dir.path}${Platform.pathSeparator}.writable');
    probe.writeAsStringSync('', flush: false);
    probe.deleteSync();
    return true;
  } catch (_) {
    return false;
  }
}

/// 应用配置。
class AppStore {
  AppStore._(this._file);

  final File _file;

  /// 设备唯一 id，首次启动生成后固定不变。
  String deviceId = '';
  String deviceName = '';

  /// 已保存的服务器。
  List<ServerConnection> servers = [];

  /// 上次选中的服务器 id。
  String? lastServerId;

  /// 每台服务器最近一次被打开（进入目录或播放其中视频）的毫秒时间戳。
  ///
  /// 只记在本地：它决定首页里在线源之间的顺序，换设备后各自记各自的。
  Map<String, int> serverOpenedAt = {};

  /// 每台服务器根目录最近一次成功拉到的列表。
  ///
  /// 服务器离线时首页照常列出这些条目，但标记为离线；重新连上后会被
  /// 新拉到的列表覆盖。
  Map<String, List<BrowseEntry>> serverEntries = {};

  /// 保存下来的播放连接，顺序即添加顺序，展示时按 [StreamSource.lastOpenedAt] 排。
  List<StreamSource> streams = [];

  /// 每部片的音轨字幕偏好，键是服务器 id + 片路径。
  ///
  /// 便携版服务端只存在这里；安装版还会同步到服务端，本地这一份作为读取
  /// 失败时的兜底。详见 `player/track_prefs.dart`。
  Map<String, TrackPreference> trackPreferences = {};

  /// 是否记住每部片的音轨与字幕选择。关掉后不再读写偏好。
  bool rememberTracks = true;

  /// 进度模式：true 用服务端跨设备进度，false 只用本机记录。
  bool crossDeviceProgress = false;

  /// 片库里是否显示刮削到的海报与评分。
  ///
  /// 这只是客户端的显示开关，刮削本身在服务端做：服务端关掉刮削之后，即便
  /// 这里打开也拿不到新数据，只会显示已有记录。默认关闭——很多人的片库是
  /// 私人收藏，不希望客户端一打开就看到一堆从网上抓来的简介。
  bool useScrape = false;

  /// 用户最后一次调整的音量（0~100）。每部片都新建 Player，libmpv 默认
  /// 回到 100，所以要在本机记住；新播放沿用这个值，而不是每次重新默认。
  double volume = 100.0;

  /// 是否在播放时均衡影片内容的响度。
  ///
  /// 默认开启：对白很轻、突然爆响的片源在原始音量下很难听，压缩器会压低
  /// 峰值并抬起中低电平。想保留原始动态或做听感对比时可以关掉。
  bool audioBalance = true;

  /// 是否启用 yt-dlp 网页视频解析（默认关闭）。
  bool ytdlpEnabled = false;

  /// 手动指定的 yt-dlp 可执行文件路径；空串表示使用 PAVL 自动下载的那份。
  String ytdlpPath = '';

  /// 浏览器登录态来源：none / chrome / edge / firefox / safari。
  String browserCookies = 'none';

  static AppStore? _instance;

  /// 载入单例。
  static Future<AppStore> load() async {
    final cached = _instance;
    if (cached != null) return cached;

    final dir = appDataDir();
    await dir.create(recursive: true);
    final file = File('${dir.path}${Platform.pathSeparator}client.json');
    if (!await file.exists()) await _migrateLegacyConfig(file);
    final store = AppStore._(file);
    await store._read();
    _instance = store;
    return store;
  }

  /// 从指定配置文件载入一个独立的实例（不经过单例缓存，供测试用）。
  @visibleForTesting
  static Future<AppStore> loadFromFile(File file) async {
    final store = AppStore._(file);
    await store._read();
    return store;
  }

  /// 把老版本存在 %APPDATA%\PAVL 的配置搬到便携目录。
  ///
  /// 只在便携目录里还没有配置时搬一次；搬完保留旧文件不删，用户回退到老
  /// 版本时配对状态还在。
  static Future<void> _migrateLegacyConfig(File target) async {
    try {
      final legacy =
          File('${legacyDataDir().path}${Platform.pathSeparator}client.json');
      if (await legacy.exists()) {
        await target.writeAsString(await legacy.readAsString(), flush: true);
      }
    } catch (_) {
      // 迁移失败就当没有旧配置，用空配置起步。
    }
  }

  Future<void> _read() async {
    Map<String, Object?> json = {};
    if (await _file.exists()) {
      try {
        final decoded = jsonDecode(await _file.readAsString());
        if (decoded is Map) json = decoded.cast<String, Object?>();
      } on FormatException {
        // 文件损坏时从空配置开始，不阻断启动。
      }
    }

    deviceId = json['deviceId'] as String? ?? _newDeviceId();
    deviceName = json['deviceName'] as String? ?? Platform.localHostname;
    lastServerId = json['lastServerId'] as String?;
    crossDeviceProgress = json['crossDeviceProgress'] as bool? ?? false;
    rememberTracks = json['rememberTracks'] as bool? ?? true;
    useScrape = json['useScrape'] as bool? ?? false;
    volume = normalizeVolume(json['volume']);
    audioBalance = json['audioBalance'] as bool? ?? true;
    ytdlpEnabled = json['ytdlpEnabled'] as bool? ?? false;
    ytdlpPath = json['ytdlpPath'] as String? ?? '';
    final browser = json['browserCookies'] as String? ?? 'none';
    browserCookies = const {'none', 'chrome', 'edge', 'firefox', 'safari'}
            .contains(browser)
        ? browser
        : 'none';

    final rawServers = json['servers'];
    if (rawServers is List) {
      servers = rawServers
          .whereType<Map>()
          .map((e) => ServerConnection.fromJson(e.cast<String, Object?>()))
          .toList();
    }

    final rawPrefs = json['trackPreferences'];
    if (rawPrefs is Map) {
      rawPrefs.forEach((key, value) {
        if (key is String && value is Map) {
          trackPreferences[key] =
              TrackPreference.fromJson(value.cast<String, Object?>());
        }
      });
    }

    final rawStreams = json['streams'];
    if (rawStreams is List) {
      streams = [
        for (final item in rawStreams)
          if (item is Map) StreamSource.fromJson(item.cast<String, Object?>()),
      ].where((e) => e.id.isNotEmpty && e.url.isNotEmpty).toList();
    }

    final rawOpened = json['serverOpenedAt'];
    if (rawOpened is Map) {
      rawOpened.forEach((key, value) {
        if (key is String && value is num) {
          serverOpenedAt[key] = value.toInt();
        }
      });
    }

    final rawEntries = json['serverEntries'];
    if (rawEntries is Map) {
      rawEntries.forEach((key, value) {
        if (key is String && value is List) {
          serverEntries[key] = [
            for (final item in value)
              if (item is Map)
                BrowseEntry.fromJson(item.cast<String, Object?>()),
          ];
        }
      });
    }

    // 首次运行生成了新 id，立刻落盘，避免每次启动都变。
    if (json['deviceId'] != deviceId) await save();
  }

  static String _newDeviceId() {
    // 用时间戳 + 随机数拼一个足够唯一的 id，不引入 uuid 依赖。
    final now = DateTime.now().microsecondsSinceEpoch.toRadixString(16);
    final random = now.hashCode.toRadixString(16).padLeft(8, '0');
    return '$now-$random';
  }

  /// 给播放连接生成一个本地 id。
  static String _newStreamId() {
    final now = DateTime.now().microsecondsSinceEpoch.toRadixString(16);
    final random = now.hashCode.toRadixString(16).padLeft(8, '0');
    return 'stream-$now-$random';
  }

  /// 上一次写盘的完成信号。配置只有一份 JSON 文件，播放时防抖保存音量
  /// 可能和别的入口（如改设置、记音轨偏好）几乎同时触发；两次写盘都用
  /// 同一个 `.tmp` 再 rename，并发执行时后者会找不到已被前者挪走的临时
  /// 文件。这里把所有写盘排成队列，后一次在前一次结束（无论成败）后
  /// 再写，并且总是写当时内存里的最新值。
  Future<void> _saving = Future<void>.value();

  Future<void> save() {
    final previous = _saving;
    late final Future<void> current;
    current = () async {
      try {
        await previous;
      } catch (_) {
        // 前一次失败由它自己的调用方处理，这一次照常写最新值。
      }
      await _write();
    }();
    _saving = current;
    return current;
  }

  Future<void> _write() async {
    final json = <String, Object?>{
      'deviceId': deviceId,
      'deviceName': deviceName,
      if (lastServerId != null) 'lastServerId': lastServerId,
      'crossDeviceProgress': crossDeviceProgress,
      'rememberTracks': rememberTracks,
      'useScrape': useScrape,
      'volume': volume,
      'audioBalance': audioBalance,
      'ytdlpEnabled': ytdlpEnabled,
      'ytdlpPath': ytdlpPath,
      'browserCookies': browserCookies,
      'servers': servers.map((e) => e.toJson()).toList(),
      'streams': streams.map((e) => e.toJson()).toList(),
      'serverOpenedAt': serverOpenedAt,
      'serverEntries': serverEntries.map(
        (key, value) =>
            MapEntry(key, value.map((e) => e.toJson()).toList()),
      ),
      'trackPreferences': trackPreferences.map(
        (key, value) => MapEntry(key, value.toJson()),
      ),
    };
    final tmp = File('${_file.path}.tmp');
    await tmp.writeAsString(jsonEncode(json), flush: true);
    await tmp.rename(_file.path);
  }

  /// 偏好键。
  static String prefKey(String serverId, String path) => '$serverId::$path';

  /// 记录一部片的音轨字幕选择。
  Future<void> setTrackPreference(
    String serverId,
    String path,
    TrackPreference pref,
  ) async {
    trackPreferences[prefKey(serverId, path)] = pref;
    await save();
  }

  TrackPreference? trackPreference(String serverId, String path) =>
      trackPreferences[prefKey(serverId, path)];

  /// 只在内存里记下调整后的音量，不立刻写盘。
  ///
  /// 拖动滑条时每帧都会触发，由播放页防抖后统一调 [save]；内存中的值
  /// 始终最新，所以调完音量马上切下一个视频也能读到。
  void recordVolume(double value) {
    volume = normalizeVolume(value);
  }

  /// 这台服务器上记住了多少部片。
  int trackPreferenceCount(String serverId) {
    final prefix = '$serverId::';
    return trackPreferences.keys.where((k) => k.startsWith(prefix)).length;
  }

  /// 清掉这台服务器上的全部偏好，返回清掉的条数。
  Future<int> clearTrackPreferences(String serverId) async {
    final prefix = '$serverId::';
    final keys = trackPreferences.keys
        .where((k) => k.startsWith(prefix))
        .toList(growable: false);
    if (keys.isEmpty) return 0;
    for (final key in keys) {
      trackPreferences.remove(key);
    }
    await save();
    return keys.length;
  }

  /// 写入或更新一台服务器。
  Future<void> upsertServer(ServerConnection connection) async {
    final index = servers.indexWhere((e) => e.serverId == connection.serverId);
    if (index >= 0) {
      servers[index] = connection;
    } else {
      servers.add(connection);
    }
    lastServerId = connection.serverId;
    await save();
  }

  /// 按 id 找服务器。
  ServerConnection? serverById(String? id) {
    if (id == null) return null;
    for (final server in servers) {
      if (server.serverId == id) return server;
    }
    return null;
  }

  /// 上次使用的服务器。
  ServerConnection? get lastServer => serverById(lastServerId);

  /// 删除一台服务器。
  Future<void> removeServer(String serverId) async {
    servers.removeWhere((e) => e.serverId == serverId);
    if (lastServerId == serverId) lastServerId = null;
    serverOpenedAt.remove(serverId);
    serverEntries.remove(serverId);
    await save();
  }

  /// 记下一次打开这台服务器的时间。
  Future<void> touchServer(String serverId) async {
    serverOpenedAt[serverId] = DateTime.now().millisecondsSinceEpoch;
    await save();
  }

  /// 记住这台服务器根目录最近一次成功拉到的列表，离线时照常展示。
  Future<void> rememberServerEntries(
    String serverId,
    List<BrowseEntry> entries,
  ) async {
    serverEntries[serverId] = List<BrowseEntry>.unmodifiable(entries);
    await save();
  }

  /// 添加一条播放连接，返回保存后的记录。
  Future<StreamSource> addStream({
    required String title,
    required String url,
  }) async {
    final stream = StreamSource(
      id: _newStreamId(),
      title: title,
      url: url,
    );
    streams.add(stream);
    await save();
    return stream;
  }

  /// 删除一条播放连接。
  Future<void> removeStream(String id) async {
    streams.removeWhere((e) => e.id == id);
    await save();
  }

  /// 记下播放连接最近一次播放的时间。
  Future<void> touchStream(String id) async {
    for (final stream in streams) {
      if (stream.id == id) {
        stream.lastOpenedAt = DateTime.now().millisecondsSinceEpoch;
        break;
      }
    }
    await save();
  }
}

/// 把配置里的音量值规整到 0~100。
///
/// 旧版本没有这一项、配置被手改坏或写进 NaN 时都回到 100：
/// 宁可沿用默认，也不能让滑块拿到非法值。
double normalizeVolume(Object? raw) {
  if (raw is! num) return 100.0;
  final value = raw.toDouble();
  if (!value.isFinite) return 100.0;
  return value.clamp(0.0, 100.0);
}
