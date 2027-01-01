<img src="docs/images/logo.png" width="96" alt="PAVL">

# PAVL · Play All Videos in Lan

[English](README.en.md) | 简体中文

在局域网内部署服务端，客户端连接后直接播放服务端共享的内容。

服务端把文件按 HTTP Range 原样发出，解码全部在客户端完成。

## 快速开始

**服务端**

1. 双击 `server/pavl.exe`。程序缩到通知区域。
2. 首次运行会让你选一个要共享的文件夹；也可以带参数指定：
   `pavl.exe --root "D:\Videos"`。
3. 如果 Windows 弹出防火墙提示，点「允许访问」。
4. 右键托盘图标可以看到服务端地址和当前 PIN，在「已配对设备」里查看并吊销设备（单独吊销会先确认，也可全部吊销），也可以在「修改端口…」里把 HTTP 端口改成别的值（默认 8765；命令行 `pavl.exe --port 端口` 同样可用）。改完后客户端会自动发现新端口，手动添加过该服务器的设备需要把端口改成新值。同一菜单里的「开机自启动」可切换是否在登录 Windows 时后台自动启动服务端（写入当前用户注册表 Run 项，不需要管理员权限；关闭后移除，换目录后下一次启动会自动更新路径）。

**客户端**

Windows
1. 双击 `client/pavl_client.exe`。
2. 列表里会自动出现局域网中的服务端；没有的话手填地址与端口。
3. 第一次连需要输入服务端托盘菜单里显示的 6 位 PIN，配对一次后不再询问。

MacOS
1. 把 `PAVL.app` 拖进「应用程序」文件夹，双击运行。
2. 第一次启动时系统会问「是否允许 PAVL 查找并连接本地网络上的设备」，**必须点允许**。
   否则发现不到服务端，拉流也会被拦下。误点了拒绝可以到
   「系统设置 → 隐私与安全性 → 本地网络」重新打开。
3. 之后的使用方式与 Windows 客户端一致。
4. 点窗口左上角的红色按钮只是把窗口收进 Dock，程序继续在后台；要真正退出按 `⌘Q`。
   点 Dock 图标可以把它叫回来。

## 技术要点

服务端只用 Dart 标准库（`dart:io` / `dart:convert` / `dart:async` / `dart:math`），外加
`lpinyin` 做排序，编译产物是exe单文件，实现三个功能：

* 扫描配置里的媒体根目录，建立可浏览的树与全库索引；
* 按 HTTP Range 发文件；
* 存取播放进度与元数据回写。

客户端是 Flutter 应用，播放内核是 media_kit 封装的 libmpv。。

HDR 片源的输出分两种情况。

Windows 上，Flutter 的播放纹理是 8 位 SDR，不能承载 PQ/HLG 信号；
客户端在 mpv 识别出 HDR 素材后，把画面从纹理切到 libmpv 自己的 gpu-next/D3D11 交换链（一个位于
Flutter 窗口后方的原生宿主窗口），并通过 `target-colorspace-hint` 让目标色彩空间跟随显示设备：
系统为该显示器开启 HDR 时交换链为 R10G10B10A2 + HDR10（PQ / BT.2020），不再经过 Flutter 的 8 位
合成；系统未开 HDR 或切换失败时，mpv 自动按 SDR 输出，客户端仍用 `bt.2390` 色调映射、`perceptual`
色域映射与 BT.709 / sRGB / 203 nit 目标白。播放页在这时把背景改为透明、去掉 Flutter 视频纹理，
只保留 Flutter 绘制的标题与控制层，鼠标、进度条与快捷键不变；退出播放页、切集或出错时恢复原纹理
路径。SDR 素材完全不进入这条路径。macOS 及不支持原生输出的环境继续使用纹理 + HDR→SDR 色调映射
（`bt.2390`、目标 BT.709 / sRGB / 203 nit；旧内核不支持 `perceptual`）。
实现在 `client/lib/player/hdr_pipeline.dart`、`hdr_native_surface.dart` 与 `PlaybackController`。

互联网流媒体由客户端直接播放：地址先按协议白名单校验，只接受 HTTP(S)、RTMP(S)、
RTSP(S)，必须写全协议，不自动补全，再交给 libmpv 打开，不经过服务端，也不会把
PAVL 的鉴权头发给第三方地址；不记进度、不回写元数据、不记忆轨道。只放开播放所需的
FFmpeg 协议，避免远程清单把播放器引向本地协议。HTTPS 的根证书来自随包分发的 Mozilla CA
（curl.se `cacert.pem`），首次播放网络流时释放到应用数据目录并写入 mpv 的 `tls-ca-file`。
播放连接同样接受本机路径：Windows 盘符路径（`D:\视频\示例.mp4`）、UNC、POSIX 绝对路径、
`~/...` 与 `file://` URI；路径直接交给 libmpv 读本地文件，不经过服务端。填文件夹时按
文件名排序播放其中的视频（同目录上一个 / 下一个与播完自动连播照常可用），不递归子目录。
直播流（时长未知）只要缓冲或位置开始推进、或出现画面参数就算开始播放，不套用本地
文件的时长超时判定。Windows 与 macOS 均已实机验证；macOS 上 HTTPS 走系统信任根，
随包 CA 同样可用。

网页视频地址（B 站视频/直播、虎牙、抖音等）可通过可选的 yt-dlp 解析：在「设置 → 播放源 → 网络视频解析」里开启后，PAVL 可自动下载 yt-dlp（约 20–30 MB，来自 GitHub Release 或国内镜像并校验 SHA-256），也可以手动下载后填写路径。解析出的直链与请求头交给 libmpv，音视频分离的格式（如 DASH）会加载外挂音轨。yt-dlp 是第三方工具（Unlicense），不做 DRM 破解；会员/DRM 内容、需要登录的内容（配置 Cookie 后可能可看）与不支持的站点会给出明确提示。未开启时网页地址仍按直链尝试播放。
登录 Cookie 可在同一设置页导入/粘贴（Netscape 格式 cookies.txt，保存在客户端数据目录，只在本机使用，不上传服务端、不写日志）；解析时通过 `--cookies` 传给 yt-dlp 并写回更新的 Cookie。也可以选择「浏览器登录态」：每次解析用 `--cookies-from-browser` 读取该浏览器当前登录态，不保存 Cookie 副本；失败时回退到 cookies.txt 并提示原因。解析需要联网，离线时无法解析在线网页视频。

### 数据存放

两端都先确认「程序所在目录能不能写」，而不是「有没有走安装程序」——服务端只有一个 exe，
所谓安装版只是被放进了 `Program Files` 这类只读位置。

| 形态 | 判定 | 服务端数据 | 客户端数据 |
| --- | --- | --- | --- |
| 便携版 | 程序目录可写 | `<程序目录>/PAVL-data/` | `<程序目录>/PAVL-data/` |
| 安装版 | 程序目录只读 | `%APPDATA%\PAVL`（macOS / Linux 依次退到 `~/Library/Application Support/PAVL`、`$XDG_CONFIG_HOME/pavl`） | 同左 |

服务端首次以便携形态启动时，会把 `%APPDATA%\PAVL` 里的 `config.json`、`devices.json`、
`progress.json`、`prefs.json`、`meta.json` 复制过来，只复制目标不存在的那几个，旧文件保留。

`dart run bin/pavl.dart` 这种由解释器启动的进程一律按安装版处理，否则配置会写进 Dart SDK 的
`bin/` 目录。想临时指定数据目录，设环境变量 `PAVL_DATA_DIR` 即可。

### 音轨与字幕记忆存储

每部片选过的音轨、字幕轨（含手动挑选的外挂字幕）都会记下来，下次打开自动恢复。存放位置跟着
服务端的形态走：

* **便携版服务端**——存在客户端的 `PAVL-data/client.json`。
* **安装版服务端**——存在服务端的 `prefs.json`，按「设备 × 影片」两层记录：

```json
{
  "<相对路径>": {
    "devices": {
      "<设备 id>": {
        "audio": "2",
        "audioLang": "zho",
        "subtitle": "1",
        "subtitlePath": null,
        "updatedAt": 1730000000000
      }
    }
  }
}
```

同一部片在不同机器上的记忆互不干扰，不跨设备同步。

形态由 `/api/v1/info` 的 `storage` 字段告诉客户端，值为 `portable` 或 `installed`；老版本服务端
没有这个字段，按便携处理（行为与升级前一致）。

几个刻意的取舍：

* **不用 SMB**。服务端发 HTTP 就够，客户端不需要挂载网络盘，也不必把 FFmpeg 的 SMB 后端链进来。
* **不做转码**。转码是这套方案里唯一会把 CPU 吃掉、把界面拖慢的环节，去掉它之后服务端才可能这么小。
* **PIN 与系统账号无关**。家用场景不需要账号体系，一次性 PIN 换令牌即可；已配对设备可在服务端托盘菜单里查看并吊销（单独或全部），被吊销的设备需要重新输入 PIN 配对。
* **服务端不解析视频**。时长和编码信息由播放过的客户端在打开时回写，没播过的文件就显示大小。

### 刮削

刮削在服务端做，联网请求只由服务端发出，客户端不与外部站点直接通信。默认关闭，需要时在
设置 - 播放 - 「片库」里打开。

三个来源，可各自勾选：

| 来源 | 检索 | 详情 | 说明 |
|-|-|-|-|
| 豆瓣 | `m.douban.com/rexxar/api/v2/search/subjects` | `m.douban.com/rexxar/api/v2` | 中文信息最全，海报与简介都有；网页版有验证页拦截，只能用接口。另有 `subject_suggest` 与 `search_suggest` 两个接口做兜底 |
| IMDb | `v2.sg.media-imdb.com/suggestion/x` | `v3-cinemeta.strem.io` | 英文名、评分与简介；imdb.com 本体对脚本请求不返回内容 |
| B站 | `api.bilibili.com/x/web-interface/search/all/v2` | 同上回查 | 适合国产片与在 B 站有投稿的内容，条目本身是视频而不是影片 |

**匹配规则**。片名经 `parseFileName` 去掉发布组、分辨率、编码等噪音后去检索，候选按标题相似度
打分，完全一致 100 分，命中年份、类型再加分。「强命中」（100 分以上）才会在自动匹配时被采纳。
几条同分且年份互不相同的候选（例如《东方快车谋杀案》有 1974、2010、2015、2017 四版）会被
降级成弱命中，留给用户手选。同一部剧的不同季不算歧义。

**存放在哪**。记录写在服务端的 `scrape.json`，海报下载到同级的 `posters/`，客户端只在片库里
读取展示。一部剧只抓一次，按文件夹路径共享给它的每一集，所以换集标记时不用重新刮。客户端
设置里的「显示刮削信息」是纯显示开关：关掉后这台设备不再显示海报与评分，服务端记录不受影响。

**限速**。豆瓣 2000ms、B 站 400ms、IMDb 250ms 一次，同一次运行内按来源串行。自动刮削在后台
跑，进度不影响浏览。

### 更新

设置 - 关于 里的客户端版本号、服务端托盘菜单里的版本项都可以点击检查更新。从 GitHub 取最新
release 与当前版本比较。发现新版本后可以直接下载并就地替换，重启后就是新版，配对状态、
播放进度、片库索引等自动保留。

包按平台挑：Windows 客户端取 `PAVL_windows_client_portable_<版本>.zip`，Windows 服务端取
`PAVL_windows_server_portable_<版本>.zip`，macOS 取 `PAVL_macos_client_<版本>.zip`。下载走
多路 Range 分块，支持自动重试和断点续传。

替换那一步必须由**当前正在运行的那份程序**自己做。刚下载的 exe 未必认识 `--apply-update`
这个参数（0.2.2 及更早的版本都是这样），把它拉起来只会当普通启动，抢不到端口就退，文件
一个都铺不上。所以程序先把自己复制一份到数据目录当替身，替身等旧进程真正退出之后再铺文件、
再拉起新本体。macOS 上 Flutter 不把命令行参数传给 `main`，同一个路径改用环境变量传递。

Windows 不允许覆盖正在运行的 exe，所以替换时先把旧的改名成 `.old` 再写新的，下次启动时清掉
残留；macOS 是整个 `.app` 换掉，旧的挪成 `<App>.app.old`。

要替换哪个 `.app` 是从当前可执行文件的位置反推出来的，不去安装目录里翻找第一个 `.app`——
macOS 的安装目录常常就是 `/Applications`，那里躺着一堆别人的应用，认错一次就会把邻居改名
覆盖掉。这条约束有集成测试守着：`client/integration_test/macos_update_test.dart` 会在安装
目录里放一个名字排在最前的诱饵 `.app`，跑完整条更新链路后必须完好。该测试会真下载、真替换、
真退出，所以默认跳过，要用 `--dart-define=PAVL_TEST_UPDATE=1` 显式打开（参数见文件头）。

## 目录

```
PAVL/
├─ server/                     服务端（Dart 控制台程序）
│  ├─ bin/pavl.dart            命令行入口
│  └─ lib/
│     ├─ config.dart           配置读写、媒体根目录
│     ├─ media.dart            扩展名识别、文件名解析
│     ├─ sort_key.dart         全项目唯一的排序规则（拼音、数字、大小写）
│     ├─ library.dart          目录树、全库索引、缓存、进度、元数据与播放偏好
│     ├─ library_groups.dart   片库的目录收拢与分页单位
│     ├─ scrape/               刮削：来源适配、匹配打分、记录与海报存储、后台任务
│     ├─ auth.dart             PIN 配对、令牌、设备管理
│     ├─ autostart.dart        Windows 开机自启动（当前用户注册表 Run 项）
│     ├─ discovery.dart        UDP 广播发现
│     ├─ streaming.dart        HTTP Range 发文件
│     ├─ subtitle_match.dart   外挂字幕匹配
│     ├─ update.dart           检查发布、下载、解压与就地替换
│     ├─ native_dialogs.dart   原生选择框与消息框
│     ├─ tray.dart             托盘图标与菜单
│     ├─ tray_icon.dart        内嵌的托盘图标资源
│     └─ pavl_server.dart      路由与鉴权
├─ client/                     Flutter 客户端（Windows / macOS）
│  ├─ lib/api/                 HTTP 客户端与局域网发现
│  ├─ lib/core/                自动更新的检查、下载与就地替换
│  ├─ lib/store/               本地配置与数据目录
│  ├─ lib/player/              播放控制封装
│  ├─ lib/ui/                  首页、浏览、片库、播放、设置（含播放源）、配对
│  ├─ lib/util/                日志、平台差异
│  ├─ assets/LICENSE.txt       许可全文（打进包内，设置页「关于 → 许可」直接读它）
│  ├─ assets/fonts/            界面字体与许可
│  ├─ windows/                 Windows 平台工程
│  └─ macos/                   macOS 平台工程
├─ scripts/                   品牌资源、构建、打包与界面验证脚本
└─ docs/images/               文档截图
```

## 构建

**服务端**

```
cd server
dart pub get
dart compile exe bin/pavl.dart -o ../build/pavl.exe
cd .. && python scripts/embed_icon.py     # 给 exe 补应用图标
```

`dart compile exe` 不接受图标参数，编出来的 exe 里没有任何图标资源，资源管理器和任务栏会
显示系统默认的空白程序图标（托盘图标不受影响，那是运行时另画的）。`embed_icon.py` 用
pywin32 把 `client/windows/runner/resources/app_icon.ico` 写进 exe 的 `RT_ICON` 与
`RT_GROUP_ICON`，原有资源原样保留；已经带图标的 exe 会自动跳过，重复执行没有副作用。
`scripts/package.py --server` 在打包前会自动调它一次，因此用打包脚本出包时这一步可以省略。

**客户端**（Windows）

```
python scripts/setup_media_kit_deps.py    # 预置 libmpv 与 ANGLE
cd client
flutter pub get
flutter build windows --release --dart-define=PAVL_VERSION=0.2.8
```

`setup_media_kit_deps.py` 会把 PAVL 使用的 libmpv / ANGLE 预编译包下载到指定位置，避免
CMake 在构建时联网下载失败。国内网络下这一步尤其必要。libmpv 用的是
`client/third_party/media_kit_libs_windows_video` 里切过的 zhongfly LGPL 构建
（带 `acompressor` / `alimiter` 滤镜），不再是 media_kit 原包里的旧版；升级依赖时不要把它覆盖回去。

**客户端**（macOS，在 Mac 上执行）

```
cd client
flutter pub get
flutter build macos --release --dart-define=PAVL_VERSION=0.2.8
```

版本号写在 `pubspec.yaml` 里，但 Flutter 不会把它编进代码，所以设置页的「关于」要显示版本时
得靠 `--dart-define` 注入。漏掉这个参数不会导致构建失败，只是「关于」里显示回落到默认值。

macOS 上 libmpv 由 `client/third_party/media_kit_libs_macos_video` 在 `pod install` 阶段从
kuraku-libmpv 下载 xcframework（同样带压缩与限幅滤镜），不需要额外脚本。如果 GitHub 下载慢，可先把
压缩包放到该包的 `macos/.cache/xcframeworks/` 目录下，文件名见其 `macos/Makefile`。
新版 Xcode 只接受 12.0 及以上的部署目标（实测 27.2 支持区间为 12.0 至 27.2.x），而依赖的
podspec 仍写着 10.9，`macos/Podfile` 里的 `post_install` 会逐 target 覆盖成 12.0——这一项不要删，
否则每次 `pod install` 都会把旧值写回去并导致编译失败。

**打包**

服务端与客户端分开发布，按需下载。

```
python scripts/package.py --server --zip     # 服务端
python scripts/package.py --portable --zip   # Windows 客户端（便携版）
python scripts/package.py --macos --zip      # macOS 客户端
python scripts/package.py --all --zip        # 当前平台上能打的全打
```

产物命名规则：

```
软件名_平台名_客户端/服务端_便携版_版本号
```

* 便携版这一段只在便携形态上出现，安装版省略。Windows 的服务端与客户端都是便携形态
  （解压即用、删目录即卸载），所以两者都带 `portable`；macOS 是一个拖进「应用程序」的
  `.app`，不带。
* 平台名取 `windows` / `macos` / `linux`。

当前三个包：

| 包名 | 内容 |
| --- | --- |
| `PAVL_windows_server_portable_<版本>` | `pavl.exe`、运行说明与 `LICENSE.txt` |
| `PAVL_windows_client_portable_<版本>` | `pavl_client.exe`、运行时 DLL、`data/`、说明与 `LICENSE.txt` |
| `PAVL_macos_client_<版本>` | `PAVL.app`、安装说明与 `LICENSE.txt` |

三个包都带一份 `LICENSE.txt`：lpinyin（BSD 2-Clause）、Dart 运行时与 Flutter（BSD-3-Clause）、
MiSans（Apache 2.0）都要求再分发时随附版权声明，而用户拿到的是解压出来的文件夹，
只在代码仓库里放一份不够。

`.app` 的压缩必须在 macOS 上用 `ditto` 完成，普通 zip 会丢掉符号链接与可执行权限，解压后起不来。

## 开发约定

* 脚本一律 Python，UTF-8 编码；构建、打包、界面截图脚本都放 `scripts/`。
* Dart 源码不要用正则批量替换，改用精确字面量替换，避免误伤。
* 生成物不入库：`build/`、`client/build/`、`dist/`、`.dart_tool/`、临时目录。
* 文档与截图不写真实环境：地址用 `192.168.1.10` 这类示例，设备只写平台名；本地路径、账号、
  端口等除说明构建所必需外不出现。

## 平台状态

| 平台 | 状态 |
|-|-|
| Windows 服务端 | ✅ 完整可用 |
| Windows 客户端 | ✅ 完整可用 |
| macOS 客户端 | ✅ 完整可用 |
| Linux 服务端 | 可编译，缺托盘与原生选择框 |
| Android / iOS / Android TV | 未开始 |
| Apple TV | 不做 |

服务端的协议与路由本身不依赖 Windows，移植到其它平台主要工作在于托盘与原生选择框的替代实现。

## 已知限制

* 服务端只有 Windows 版本；在其它平台可以编译运行，但缺少托盘菜单。
* 需要用户自行放行防火墙端口，暂未做自检提示。
* macOS 客户端首次运行需要同意「本地网络」权限。误点拒绝后系统不再询问，此时客户端手动广播一轮
  若一台服务器都没应答，会退而去探已配对过的服务器地址；仍然连不上时才提示去
  「系统设置 → 隐私与安全性 → 本地网络」检查。
* 豆瓣按 IP 限流，片库里条目多时一轮自动刮削会有挖不到的，隔一段时间重跑即可。
* 自动更新是 0.2.4 才有的功能，0.2.3 及更早的版本没有入口，需要手动换一次包。
* 0.2.5 起的客户端兼容 0.2.2 及更早服务端的片库响应：旧服务端没有文件夹收拢，片库直接平铺每个视频；
  文件夹收拢、展开与集数显示需要服务端为 0.2.3 及以上。
* 更新期间服务端会重启，正在播放的客户端会断开；没有「稍后更新」的排期能力，也没有增量更新，
  每次都是整包下载。
* macOS 客户端随包的 libmpv 仍是旧内核（mpv 0.36，legacy gpu 渲染器），没有 gpu-next / libplacebo：
  HDR10 / HLG 能识别并应用其支持的 `bt.2390` 色调映射与目标色彩空间，但感知色域映射不受支持
  （内核日志为 `Gamut mapping mode unsupported by vo_gpu, falling back.`）；Dolby Vision
  Profile 5 会被当作 bt.709 解码而偏色，Profile 8.1 按 HDR10 处理（RPU 不参与）。Windows 端
  已完整验证；macOS 已实机验证网络流播放与 HDR10 / HLG 识别，Dolby Vision 需等内核升级。
* 网络流中的网页视频地址依赖可选的 yt-dlp（需在设置中开启并自动下载或指定路径）：不做 DRM 破解，
  爱奇艺/腾讯/优酷等会员或 DRM 内容一般无法播放；抖音直播、快手等 yt-dlp 当前不支持的站点会明确提示；
  需要登录的内容需要导入 cookies.txt 或选择浏览器登录态（会员/DRM 内容仍不可解）。未开启 yt-dlp 时
  网页地址仍按直链尝试播放。解析与在线播放都需要联网。
* Windows 的 HDR 直通要求系统已为该显示器开启 HDR（「设置 → 系统 → 显示 → 使用 HDR」），
  且播放器窗口位于 HDR 显示器上；系统未开 HDR 时自动回落为 SDR 色调映射，不会报错。
  这条路径的画面由原生 D3D11 交换链提供，Flutter 只绘制透明背景上的控制层。

## 许可

代码为本项目原创，按 **MIT + NO CLAUDE License（MITNC-1.0）** 发布，见 [LICENSE](LICENSE)；规范标识符为 `LicenseRef-MITNC-1.0`。条款以 MIT 为基础，对 Anthropic, PBC 及其关联方、为其行事的个人与自动化系统（含 Claude、Claude Code 等）排除全部许可与文本数据挖掘授权，其余任何人可自由使用、修改、再分发与商用。按上游说明，它属于 source-available 许可，不是 OSI 认可的开源许可，GitHub 会显示为 `Other`。

同一份全文也随客户端打进包里（`client/assets/LICENSE.txt`），设置页的「关于 → 许可」直接读它
并弹窗显示，因此不依赖安装目录里是否还留着 `LICENSE.txt`。`scripts/package.py` 在打包前会
校验这两份逐字节一致。

客户端内含的第三方组件：

* **libmpv**（mpv 本体 LGPL-2.1-or-later。Windows 使用 zhongfly LGPL 构建、FFmpeg 以 LGPLv3
  静态链接，分发时组合库按 LGPL-3.0-or-later；macOS 使用 kuraku-libmpv 重建的 Avfilter，
  mpv 与 FFmpeg 组件按 LGPL-2.1-or-later 分发）。
  随客户端分发的构建已关闭 GPL 组件，通过动态链接使用；具体版本、来源与源码地址见 [LICENSE](LICENSE)
  的第三方组件段，GPL-3.0 / LGPL-3.0 / LGPL-2.1 全文也随许可一并附上。
* **界面字体 MiSans**，按 Apache License 2.0 随程序分发。打包的是完整可变字体
  `MiSansVF.ttf`，未做子集化或改刻；许可证要求再分发时保留许可与声明，两者都在仓库里：
  * `client/assets/fonts/MiSans-LICENSE.txt` —— Apache License 2.0 全文
  * `client/assets/fonts/NOTICE.txt` —— 字体来源、用途与未修改声明
* **lpinyin**（BSD 2-Clause），服务端用它把汉字转成拼音做排序。字典编进 `pavl.exe`，
  运行时不加载外部文件，但再分发二进制时仍需随附其版权声明，全文见 [LICENSE](LICENSE)。
* **Dart 运行时**（BSD-3-Clause），随 `dart compile exe` 的产物内嵌。
