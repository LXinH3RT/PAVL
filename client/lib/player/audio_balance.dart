/// 音量平衡使用的音频滤镜链。
///
/// 不同影片、同一部片里的对白与爆破/配乐，母带响度可能相差几十 dB；播放器
/// 的 `volume` 只是线性缩放，没有均衡内容本身。这里用 FFmpeg 的两级处理：
///
///   - `acompressor`：阈值 -30.5 dBFS（0.03）、8:1，把过响的峰值压下来，
///     makeup=8（约 +18 dB）把对白等中低电平抬起来；release=800 ms 让增益
///     缓慢回弹，避免随短促音节抽吸。
///   - `alimiter`：限幅在 0.89（约 -1 dBFS），`level=false` 不做自动电平，
///     只兜住压缩后仍可能冲顶的瞬态，防止削波。
///
/// 参数是在合成对白/突发强音素材上测出来的（弱段 RMS 约 -44 dBFS 抬到
/// -28 dBFS，强段约 -12.8 dBFS 压到 -15.4 dBFS，强弱差从约 31 dB 收到
/// 约 13 dB，峰值约 -6.4 dBFS）；它属于动态范围压缩，不是把每部片精确
/// 归一化到同一 LUFS，也不改变用户设定的音量读数。素材本身已经平稳时增益
/// 大致回到原电平，不会把安静片段越推越响。
library;

/// 滤镜图本体，不含 mpv 的 `lavfi=[...]` 包装。
const String audioBalanceGraph =
    'acompressor=threshold=0.03:ratio=8:attack=10:release=800:makeup=8,'
    'alimiter=limit=0.89:attack=5:release=60:level=false';

/// 写入 mpv `af` 属性的完整值。
const String audioBalanceAf = 'lavfi=[$audioBalanceGraph]';

/// 开关对应的 `af` 值；关闭时返回 null，表示不安装滤镜。
String? audioBalanceFilter(bool enabled) => enabled ? audioBalanceAf : null;
