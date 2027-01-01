import 'package:flutter_test/flutter_test.dart';
import 'package:pavl_client/player/hdr_pipeline.dart';

void main() {
  group('HDR 素材识别', () {
    test('PQ 与 HLG 传输函数识别为 HDR', () {
      expect(isHdrSource(primaries: 'bt.2020', gamma: 'pq'), isTrue);
      expect(isHdrSource(primaries: 'bt.2020', gamma: 'hlg'), isTrue);
      expect(isHdrSource(gamma: 'SMPTE2084'), isTrue);
      expect(isHdrSource(gamma: 'arib-std-b67'), isTrue);
    });

    test('Dolby Vision 原色标记也识别为 HDR', () {
      expect(isHdrSource(primaries: 'dolbyvision'), isTrue);
      expect(isHdrSource(primaries: 'DolbyVision', gamma: 'pq'), isTrue);
      expect(
        isHdrSource(primaries: 'bt.2020', gamma: 'pq', colormatrix: 'dolbyvision'),
        isTrue,
      );
    });

    test('SDR 素材不误判', () {
      expect(isHdrSource(primaries: 'bt.709', gamma: 'bt.1886'), isFalse);
      expect(isHdrSource(primaries: 'bt.709', gamma: 'gamma2.2'), isFalse);
      expect(isHdrSource(primaries: 'bt.601-525', gamma: 'bt.1886'), isFalse);
      expect(isHdrSource(), isFalse);
      expect(isHdrSource(gamma: ''), isFalse);
    });
  });

  group('HDR 输出配置', () {
    test('色调映射固定为 bt.2390，色域映射为感知模式', () {
      expect(hdrBaseOptions['tone-mapping'], 'bt.2390');
      expect(hdrBaseOptions['gamut-mapping-mode'], 'perceptual');
    });

    test('HDR 目标显式为 BT.709 / sRGB / 203 nit', () {
      expect(hdrTargetOptions['target-prim'], 'bt.709');
      expect(hdrTargetOptions['target-trc'], 'srgb');
      expect(hdrTargetOptions['target-peak'], '203');
    });

    test('SDR 目标恢复 mpv 默认，不改动既有 SDR 观感', () {
      expect(sdrTargetOptions, {
        'target-prim': 'auto',
        'target-trc': 'auto',
        'target-peak': 'auto',
      });
    });

    test('基础选项与目标选项的键互不重叠', () {
      expect(
        hdrBaseOptions.keys.toSet().intersection(sdrTargetOptions.keys.toSet()),
        isEmpty,
      );
      expect(
        hdrBaseOptions.keys.toSet().intersection(hdrTargetOptions.keys.toSet()),
        isEmpty,
      );
    });
  });

  group('mpv 属性回读比较', () {
    test('数值选项按数值比较，容忍 mpv 的小数规范化', () {
      expect(mpvOptionValueMatches('target-peak', '203.000000', '203'), isTrue);
      expect(mpvOptionValueMatches('target-peak', '203', '203'), isTrue);
      expect(mpvOptionValueMatches('target-peak', '100.000000', '203'), isFalse);
    });

    test('auto 与字符串选项不区分大小写', () {
      expect(mpvOptionValueMatches('target-trc', 'auto', 'auto'), isTrue);
      expect(mpvOptionValueMatches('target-prim', 'BT.709', 'bt.709'), isTrue);
      expect(mpvOptionValueMatches('tone-mapping', 'bt.2390', 'bt.2390'), isTrue);
      expect(mpvOptionValueMatches('target-trc', 'gamma2.2', 'srgb'), isFalse);
    });

    test('空值与异常值不算匹配', () {
      expect(mpvOptionValueMatches('target-trc', '', 'srgb'), isFalse);
      expect(mpvOptionValueMatches('target-peak', 'auto', '203'), isFalse);
    });
  });

  group('HDR 类型日志标签', () {
    test('按传输特性与原色归类', () {
      expect(hdrKindLabel(primaries: 'bt.2020', gamma: 'pq'), 'HDR10（PQ）');
      expect(hdrKindLabel(primaries: 'bt.2020', gamma: 'hlg'), 'HLG');
      expect(hdrKindLabel(primaries: 'dolbyvision', gamma: 'pq'), 'Dolby Vision');
      expect(
        hdrKindLabel(primaries: 'bt.2020', gamma: 'pq', colormatrix: 'dolbyvision'),
        'Dolby Vision',
      );
      expect(hdrKindLabel(primaries: 'bt.2020', gamma: 'arib-std-b67'), 'HLG');
      expect(hdrKindLabel(primaries: 'bt.2020', gamma: 'unknown'), 'HDR');
    });
  });

  group('原生 HDR 输出选项', () {
    test('不写死 SDR 目标，交给 mpv 按显示设备选择 HDR10', () {
      expect(nativeHdrTargetOptions['target-colorspace-hint'], 'yes');
      expect(nativeHdrTargetOptions['target-prim'], 'auto');
      expect(nativeHdrTargetOptions['target-trc'], 'auto');
      expect(nativeHdrTargetOptions['target-peak'], 'auto');
      // 目标色彩空间不写死成 bt.709 / srgb / 203，否则等于没绕过 Flutter 纹理。
      expect(nativeHdrTargetOptions.containsKey('tone-mapping'), isFalse);
    });
  });
}
