/// HDR 素材的色调映射与色彩空间配置。
///
/// 播放器的画面最终经 media_kit_video 输出为一张 8 位 SDR 纹理（Windows 走
/// ANGLE 的 GLES 表面，macOS 走 CGL 的 OpenGL 表面），Flutter 再按 sRGB
/// 合成到窗口里。因此播放链路无法把 PQ/HLG 的 HDR 信号直接交给显示器，
/// 正确做法是在 libmpv 内完成 HDR → SDR 的色调映射与色域映射：
///
///   - 色调映射：`bt.2390`。相对 gpu-next 的默认 `spline`，在 1000 nit
///     素材、203 nit 目标白的实测里，暗部与中间调更接近原 SDR 参考画面，
///     高光仍平滑压到目标白以内。
///   - 色域映射：`perceptual`（gpu-next / libplacebo）。BT.2020 的饱和色
///     映射到 BT.709 时做感知均衡，而不是逐通道硬裁导致色相偏移。
///   - 目标色彩空间：显式 `target-prim=bt.709`、`target-trc=srgb`、
///     `target-peak=203`。Flutter 合成按 sRGB 解码，若沿用 mpv 的 auto
///     （HDR 转 gamma 2.2），暗部会略亮；显式 sRGB 与合成器的解码曲线一致。
///     203 nit 是 SDR 参考白，也是 HDR 色调映射的常用目标显示峰值。
///
/// 目标相关选项只在 mpv 解析出素材确实是 PQ/HLG 后才切换；SDR 素材保持
/// mpv 默认（auto），不改变既有 SDR 影片的观感。mpv 的 HDR10+ 动态元数据、
/// Dolby Vision RPU（经 libplacebo）会在这条 gpu-next 管线内一并生效。
library;

/// 写进 mpv 的色调映射算法。
const String hdrToneMapping = 'bt.2390';

/// 写进 mpv 的色域映射算法（旧版播放内核不认识时会回退到默认值）。
const String hdrGamutMapping = 'perceptual';

/// SDR 输出纹理按 BT.709 原色编码（sRGB 与 BT.709 共用原色）。
const String hdrTargetPrimaries = 'bt.709';

/// Flutter 纹理按 sRGB 解码，目标传输曲线显式设为 sRGB。
const String hdrTargetTransfer = 'srgb';

/// SDR 目标显示白亮度（nit）。
const String hdrTargetPeak = '203';

/// 检测到 HDR 素材后写入的色调映射与色域映射算法。SDR 素材完全不写这些
/// 选项，沿用 mpv 默认，保证既有 SDR 画面不受影响。
const Map<String, String> hdrBaseOptions = {
  'tone-mapping': hdrToneMapping,
  'gamut-mapping-mode': hdrGamutMapping,
};

/// HDR 素材要显式切到的 SDR 目标色彩空间。
const Map<String, String> hdrTargetOptions = {
  'target-prim': hdrTargetPrimaries,
  'target-trc': hdrTargetTransfer,
  'target-peak': hdrTargetPeak,
};

/// SDR 素材的目标色彩空间：交还 mpv 的 auto，保持原有观感。
const Map<String, String> sdrTargetOptions = {
  'target-prim': 'auto',
  'target-trc': 'auto',
  'target-peak': 'auto',
};

/// 原生 HDR 输出（Windows 上 mpv 自己的 gpu-next/D3D11 交换链）的目标色彩
/// 空间：不写死 SDR 目标，交给 mpv 通过 `target-colorspace-hint` 按素材与
/// 系统 HDR 状态选择 HDR10 交换链或自动回落到 SDR。写死 BT.709/sRGB/203 nit
/// 会把 HDR 片源压成 SDR，等于没有绕过 Flutter 的 8 位纹理。
const Map<String, String> nativeHdrTargetOptions = {
  'target-colorspace-hint': 'yes',
  'target-prim': 'auto',
  'target-trc': 'auto',
  'target-peak': 'auto',
};

/// 根据 mpv 的 `video-params` 判断素材是否为 HDR。
///
/// `gamma` 为 `pq`（SMPTE ST 2084，HDR10 / Dolby Vision 的基础层）或
/// `hlg`（ARIB STD-B67）即 HDR。部分内核把 Dolby Vision 单独标成
/// `primaries=dolbyvision` 或 `colormatrix=dolbyvision`（Profile 5 实测
/// 是后者），因此也按这些名字识别一次。
bool isHdrSource({String? primaries, String? gamma, String? colormatrix}) {
  final g = gamma?.trim().toLowerCase();
  if (g == 'pq' || g == 'hlg' || g == 'smpte2084' || g == 'arib-std-b67') {
    return true;
  }
  return primaries?.trim().toLowerCase() == 'dolbyvision' ||
      colormatrix?.trim().toLowerCase() == 'dolbyvision';
}

/// 写入后回读属性值时的宽松比较：mpv 会把数值选项规范成带小数的形式
/// （例如 `203` → `203.000000`），其余字符串不区分大小写。
bool mpvOptionValueMatches(String key, String applied, String wanted) {
  final a = applied.trim();
  final w = wanted.trim();
  if (w.toLowerCase() == 'auto') return a.toLowerCase() == 'auto';
  if (key == 'target-peak' || key == 'target-contrast') {
    final av = double.tryParse(a);
    final wv = double.tryParse(w);
    if (av != null && wv != null) return (av - wv).abs() < 0.001;
  }
  return a.toLowerCase() == w.toLowerCase();
}

/// 日志里显示的色彩类型。
String hdrKindLabel({String? primaries, String? gamma, String? colormatrix}) {
  final g = gamma?.trim().toLowerCase();
  if (primaries?.trim().toLowerCase() == 'dolbyvision' ||
      colormatrix?.trim().toLowerCase() == 'dolbyvision') {
    return 'Dolby Vision';
  }
  if (g == 'hlg' || g == 'arib-std-b67') return 'HLG';
  if (g == 'pq' || g == 'smpte2084') return 'HDR10（PQ）';
  return 'HDR';
}
