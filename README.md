<img src="docs/images/logo.png" width="96" alt="PAVL">

# PAVL · Play All Videos in Lan

[English](README.en.md) | 简体中文

局域网里放视频：一台 Windows 电脑跑服务端，把自己的视频文件夹共享出去；同一网络里的其它
设备用客户端连上看。服务端不解码、不转码，把文件按 HTTP Range 原样发出去，解码全部交给客户端，
所以 MKV / HEVC / AV1 / ASS 字幕 / PGS 图形字幕都能原样播。

![连接服务器](docs/images/client-connect.png)

## 它解决什么

家用网络里最省事的做法是「一台机器存片，其它设备看」。但常见方案各有各的麻烦：DLNA 拖动进度条
要等转码，SMB 在移动端支持参差，网盘类的播放器又不认内嵌字幕。

PAVL 把这件事拆成两半：

* **服务端只管发文件**——扫描目录建索引、按 Range 发字节、存播放进度。不碰视频内容，所以单文件
  一个小 exe 就够，常驻内存也低。
* **客户端只管解码**——自带 libmpv，MKV、HEVC、AV1、ASS 富文本字幕、PGS 图形字幕直接放，不需要
  服务端做任何转封装。

拆开之后，性能瓶颈只剩网络本身：千兆局域网里拖动进度条是毫秒级响应，服务端 CPU 基本不动。

它不做的：不做转码、不做下载缓存、不做公网访问。片源格式由客户端决定，不由服务端决定。

刮削属于可选项：默认关闭，打开后由服务端代为去找海报与简介，见「刮削」一节。

## 功能

| | |
|-|-|
| **发现** | 局域网 UDP 广播自动发现服务端；记住上次的地址优先直连；也可以手填 IP |
| **配对** | 6 位 PIN 一次性配对，换 32 字节令牌，之后自动登录；服务端可查看并吊销已配对设备 |
| **首页** | 打开即平铺展示所有播放源共享的文件夹与视频，不按来源分组、不显示来源标题。顺序为：在线服务器的文件夹与视频（服务器按最近打开时间排），接着是按最近打开时间排的播放连接（不显示在线状态），最后是离线服务器上次缓存的内容（整行变暗、标注来源与「离线」，点击条目会尝试重连） |
| **浏览** | 按目录逐层浏览，显示条目数与文件大小；面包屑可回跳任意一级；没有媒体文件的目录自动隐藏 |
| **排序** | 由服务端统一排序：文件夹在前、数字按数值（`第2集` 在 `第10集` 前）、字母不分大小写、汉字按拼音。也可按大小、修改时间排 |
| **片库** | 按文件夹收拢：文件夹行显示最多两层目录名与集数，点开展开各集；只含一个视频的文件夹直接显示成视频。按名称排、按关键词搜索、滚动到底自动加载下一页，顶部带最近播放（看到 90% 以上的不算） |
| **刮削** | 可选。打开后服务端按片名去豆瓣、IMDb、B 站找海报、年份、评分与简介，片库的文件夹行换成海报；同一部剧只抓一次，各集共用 |
| **播放** | 播放暂停、±10 秒、进度拖拽、0.5x–2.0x 变速、音量、全屏；同一文件夹内有多个视频时提供上一个 / 下一个，播完自动连播下一集（最后一个播完退回列表）；播放期间阻止系统休眠与熄屏，暂停或退出即释放 |
| **HDR** | Windows 客户端：HDR10、HLG、Dolby Vision（实测 Profile 5 与 Profile 8.1）；系统为该显示器开启 HDR 时经原生 D3D11 交换链直接输出 HDR10（不再经过 Flutter 8 位纹理），未开启或切换失败时按 bt.2390 + 感知色域映射 + BT.709 / sRGB / 203 nit 色调映射成 SDR。SDR 素材保持原样；macOS 随包内核较旧，只能识别 HDR10 / HLG，见「已知限制」 |
| **网络流 / 本地文件** | 在「设置 → 播放源」填写网络地址或本机文件/文件夹路径（如 `D:\视频\示例.mp4`，文件夹按文件名顺序播放其中的视频）即可添加播放连接，首页直接列出；浏览页、片库页的链接按钮仍可临时粘贴地址或本地路径直接播放（HTTP(S) 的 HLS / DASH / FLV / MP4 / MKV / WebM，以及 RTMP(S)、RTSP(S)）；不经过 PAVL 服务端、不需要先配对，不写入片库进度；HTTPS 使用随包 CA 根证书校验；Windows 与 macOS 均已实机验证 |
| **选轨** | 音轨与字幕轨各自列出切换，按文件记住选择，下次打开自动恢复；换集后轨道 id 变了，会按语言、标题退到最接近的一条 |
| **字幕** | 内嵌轨与同目录外挂字幕自动匹配，主干名 + 集数优先后按相似度兜底；ASS 富文本样式照常渲染 |
| **进度** | 两种模式：只记本机，或跨设备同步（同一账号在不同机器上接着看）；列表上显示进度与百分比 |
| **续播** | 重新打开时提示上次位置，「从头开始」或「继续播放」；看到 90% 以上视为看完，不再弹窗，也不进最近播放 |
| **设置** | 独立设置页，左侧分「播放 / 播放源 / 关于」三类，窗口变窄时目录收到顶部；服务器与播放连接的添加、删除在「播放源」里直接填写，片库的刮削开关在「播放」的下半段 |
| **便携** | 服务端与 Windows 客户端的数据、日志、临时文件都落在程序同级的 `PAVL-data/`，换机器拷走即走；服务端被放进只读目录时自动改用 `%APPDATA%\PAVL` |
| **托盘** | 服务端常驻通知区域，右键可添加 / 更换 / 停止共享某个目录、查看地址与 PIN、修改 HTTP 监听端口（默认 8765，可填 1–65535，先试绑新端口成功才切换，并同步更新 UDP 发现广播与配置，占用或失败则保留原端口）；目录改动立即生效不用重启，端口改动即时切换监听 |
| **更新** | 设置 - 关于 的客户端版本号、服务端托盘菜单里的版本项都可点，检查 GitHub 上的最新发布；可下载并就地替换，重启即生效，配对状态、进度与片库索引不受影响 |
| **诊断** | 播放失败时给出原因与日志位置；日志里令牌等敏感字段脱敏 |

## 界面

| 浏览媒体库 | 剧集与文件 |
|-|-|
| ![浏览](docs/images/client-browse.png) | ![剧集](docs/images/client-episodes.png) |

| 播放 | 续播提示 |
|-|-|
| ![播放](docs/images/client-player.png) | ![续播](docs/images/client-resume.png) |

## 快速开始

**服务端**（Windows，放片的机器）

1. 双击 `server/pavl.exe`。程序缩到通知区域（任务栏右下角的 `^` 里）。
2. 首次运行会让你选一个要共享的文件夹；也可以带参数指定：
   `pavl.exe --root "D:\Videos"`。
3. 如果 Windows 弹出防火墙提示，点「允许访问」。
4. 右键托盘图标可以看到服务端地址和当前 PIN，也可以在「修改端口…」里把 HTTP 端口改成别的值（默认 8765；命令行 `pavl.exe --port 端口` 同样可用）。改完后客户端会自动发现新端口，手动添加过该服务器的设备需要把端口改成新值。

**客户端**（看片的机器）

1. 双击 `client/pavl_client.exe`。
2. 列表里会自动出现局域网中的服务端；没有的话手填地址与端口。
3. 第一次连需要输入服务端托盘菜单里显示的 6 位 PIN，配对一次后不再询问。

播放时的键盘操作：`空格` 播放 / 暂停，`←` `→` 后退 / 前进 10 秒，`↑` `↓` 音量 ±5，
`F` 全屏，`Esc` 退出全屏（非全屏时返回上一页）。
上一个 / 下一个视频在 Windows 上是 `PageUp` / `PageDown`；macOS 上没有独立的这两个键，
对应 `Fn+↑` / `Fn+↓`（全尺寸键盘上的 `PageUp` / `PageDown` 同样可用）。控制条按钮的悬浮提示会按平台显示对应的键。

音量是本机记住的设置（存在 `PAVL-data/client.json` 的 `volume`，0–100）：新开始一部电影、切上一个 / 下一个、自动连播以及重启客户端后都沿用上次调整的大小，不再回到 100。

「音量平衡」默认开启（本机设置 `audioBalance`，在「设置 → 播放」里可以关掉）：播放时用压缩器与限幅器压低突然变响的音效、配乐，抬高低音量片段，减少不同影片或同一部片不同场景之间的音量突变。它只是动态范围处理，不会把每部片精确归一化到同一响度，也不会改动你设定的音量读数；想听原始动态时关掉即可，下一次打开视频生效。

**macOS 客户端**

1. 把 `PAVL.app` 拖进「应用程序」文件夹，双击运行。
2. 第一次启动时系统会问「是否允许 PAVL 查找并连接本地网络上的设备」，**必须点允许**。
   否则发现不到服务端，拉流也会被拦下。误点了拒绝可以到
   「系统设置 → 隐私与安全性 → 本地网络」重新打开。
3. 之后的使用方式与 Windows 客户端一致。
4. 点窗口左上角的红色按钮只是把窗口收进 Dock，程序继续在后台；要真正退出按 `⌘Q`。
   点 Dock 图标可以把它叫回来。

## 技术要点

服务端只用 Dart 标准库（`dart:io` / `dart:convert` / `dart:async` / `dart:math`），再加一个
`lpinyin` 做排序，编译产物是一个 7.5 MB 左右的单文件 exe。它做三件事：

* 扫描配置里的媒体根目录，建立可浏览的树与全库索引（结果缓存，磁盘变动后重新扫描）；
* 按 HTTP Range 发文件，正确处理首段、末段、越界、跨界与无 Range 五种情形；
* 存取播放进度与元数据回写（时长、编码等由客户端探测后回传，服务端不解析视频）。

客户端是 Flutter 应用，播放内核是 media_kit 封装的 libmpv。因为解码在本地，H.265 / AV1 能不能放
取决于客户端的硬解能力，而不取决于服务端；反过来，服务端也就没有「格式支持」这个概念。

HDR 片源的输出分两种情况。Windows 上，Flutter 的播放纹理是 8 位 SDR，不能承载 PQ/HLG 信号；
客户端在 mpv 识别出 HDR 素材后，把画面从纹理切到 libmpv 自己的 gpu-next/D3D11 交换链（一个位于
Flutter 窗口后方的原生宿主窗口），并通过 `target-colorspace-hint` 让目标色彩空间跟随显示设备：
系统为该显示器开启 HDR 时交换链为 R10G10B10A2 + HDR10（PQ / BT.2020），不再经过 Flutter 的 8 位
合成；系统未开 HDR 或切换失败时，mpv 自动按 SDR 输出，客户端仍用 `bt.2390` 色调映射、`perceptual`
色域映射与 BT.709 / sRGB / 203 nit 目标白。播放页在这时把背景改为透明、去掉 Flutter 视频纹理，
只保留 Flutter 绘制的标题与控制层，鼠标、进度条与快捷键不变；退出播放页、切集或出错时恢复原纹理
路径。SDR 素材完全不进入这条路径。macOS 及不支持原生输出的环境继续使用纹理 + HDR→SDR 色调映射
（`bt.2390`、目标 BT.709 / sRGB / 203 nit；旧内核不支持 `perceptual`）。
实现在 `client/lib/player/hdr_pipeline.dart`、`hdr_native_surface.dart` 与 `PlaybackController`。

互联网流媒体由客户端直接播放：地址先按协议白名单校验（只接受 HTTP(S)、RTMP(S)、
RTSP(S)，必须写全协议，不自动补全），再交给 libmpv 打开，不经过服务端，也不会把
PAVL 的鉴权头发给第三方地址；不记进度、不回写元数据、不记忆轨道。只放开播放所需的
FFmpeg 协议，避免远程清单把播放器引向本地协议。HTTPS 的根证书来自随包分发的 Mozilla CA
（curl.se `cacert.pem`），首次播放网络流时释放到应用数据目录并写入 mpv 的 `tls-ca-file`。
播放连接同样接受本机路径：Windows 盘符路径（`D:\视频\示例.mp4`）、UNC、POSIX 绝对路径、
`~/...` 与 `file://` URI；路径直接交给 libmpv 读本地文件，不经过服务端。填文件夹时按
文件名排序播放其中的视频（同目录上一个 / 下一个与播完自动连播照常可用），不递归子目录。
直播流（时长未知）只要缓冲或位置开始推进、或出现画面参数就算开始播放，不套用本地
文件的时长超时判定。Windows 与 macOS 均已实机验证；macOS 上 HTTPS 走系统信任根，
随包 CA 同样可用。

### 数据放在哪

两端都先看「程序所在目录能不能写」，而不是「有没有走安装程序」——服务端从来只有一个 exe，
所谓安装版只是被放进了 `Program Files` 这类只读位置。

| 形态 | 判定 | 服务端数据 | 客户端数据 |
| --- | --- | --- | --- |
| 便携版 | 程序目录可写 | `<程序目录>/PAVL-data/` | `<程序目录>/PAVL-data/` |
| 安装版 | 程序目录只读 | `%APPDATA%\PAVL`（macOS / Linux 依次退到 `~/Library/Application Support/PAVL`、`$XDG_CONFIG_HOME/pavl`） | 同左 |

服务端首次以便携形态启动时，会把 `%APPDATA%\PAVL` 里的 `config.json`、`devices.json`、
`progress.json`、`prefs.json`、`meta.json` 复制过来，只复制目标不存在的那几个，旧文件保留。

`dart run bin/pavl.dart` 这种由解释器启动的进程一律按安装版处理，否则配置会写进 Dart SDK 的
`bin/` 目录。想临时指定数据目录，设环境变量 `PAVL_DATA_DIR` 即可。

### 音轨与字幕记忆存在哪

每部片选过的音轨、字幕轨（含手动挑选的外挂字幕）都会记下来，下次打开自动恢复。存放位置跟着
服务端的形态走：

* **便携版服务端**——存在客户端自己的 `PAVL-data/client.json`。便携包的文件夹常被整个拷给别人，
  把个人选择存在那边等于替别人选好了字幕。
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

同一部片在不同机器上各记各的，不跨设备同步。设置 - 播放 - 「音轨与字幕记忆」管的是要不要记，
下面的「配置存储位置」直接写明这些选择跟着谁走：便携版服务端显示「跟随本机客户端目录」，
安装版显示「跟随“服务器名”目录」。

形态由 `/api/v1/info` 的 `storage` 字段告诉客户端，值为 `portable` 或 `installed`；老版本服务端
没有这个字段，按便携处理（行为与升级前一致）。

几个刻意的取舍：

* **不用 SMB**。服务端发 HTTP 就够，客户端不需要挂载网络盘，也不必把 FFmpeg 的 SMB 后端链进来。
* **不做转码**。转码是这套方案里唯一会把 CPU 吃掉、把界面拖慢的环节，去掉它之后服务端才可能这么小。
* **PIN 与系统账号无关**。家用场景不需要账号体系，一次性 PIN 换令牌即可，吊销设备在服务端菜单里。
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

原本还打算接 1905 电影网，实测整站对非浏览器请求返回 403，因此没有做。

**匹配规则**。片名经 `parseFileName` 去掉发布组、分辨率、编码等噪音后去检索，候选按标题相似度
打分，完全一致 100 分，命中年份、类型再加分。「强命中」（100 分以上）才会在自动匹配时被采纳。
几条同分且年份互不相同的候选（例如《东方快车谋杀案》有 1974、2010、2015、2017 四版）会被
降级成弱命中，留给用户手选——自动挑错版本比不挑更麻烦。同一部剧的不同季不算歧义。

**存放在哪**。记录写在服务端的 `scrape.json`，海报下载到同级的 `posters/`，客户端只在片库里
读取展示。一部剧只抓一次，按文件夹路径共享给它的每一集，所以换集标记时不用重新刮。客户端
设置里的「显示刮削信息」是纯显示开关：关掉后这台设备不再显示海报与评分，服务端记录不受影响。

**限速**。豆瓣 2000ms、B 站 400ms、IMDb 250ms 一次，同一次运行内按来源串行。自动刮削在后台
跑，进度不影响浏览。

豆瓣按 IP 限流，连发几次就会被挡，被挡时检索接口返回空或 403，详情接口仍然正常。所以豆瓣的
检索是三接口串联（上表的 rexxar search 优先，`subject_suggest`、`search_suggest` 兜底），拿到
非空结果就用；三个都空时才把最先遇到的错误报出来，界面上能看到「哪个来源失败了、为什么」，
而是装作没搜到。

### 更新

设置 - 关于 里的客户端版本号、服务端托盘菜单里的版本项都可以点，点了会去 GitHub 取最新
release 与当前版本比较。发现新版本后可以直接下载并就地替换，重启后就是新版，配对状态、
播放进度、片库索引都留在原处。

包按平台挑：Windows 客户端取 `PAVL_windows_client_portable_<版本>.zip`，Windows 服务端取
`PAVL_windows_server_portable_<版本>.zip`，macOS 取 `PAVL_macos_client_<版本>.zip`。下载走
多路 Range 分块，失败的分块会重试，全断了也能从已落盘的部分接着下。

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
* 网络流只支持可直接访问的地址：DRM 加密流、需要登录 Cookie、特定 Referer / 自定义请求头
  或网页播放器的链接无法直接播放；也没有集成网页视频解析（yt-dlp）。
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
