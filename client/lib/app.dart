/// 应用根组件与全局主题。
library;

import 'dart:io';

import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/material.dart';

import 'store/app_store.dart';
import 'ui/home_screen.dart';

/// 全局色板（对齐 Apple 深色外观的系统色）。
///
/// 深色为主：影视内容在深色背景下观感更好，且播放页不需要切换主题。
class PavlColors {
  /// 窗口底色（systemBackground dark）。
  static const Color background = Color(0xFF1C1C1E);

  /// 分组卡片底色（secondarySystemBackground dark）。
  static const Color surface = Color(0xFF2C2C2E);

  /// 控件/悬停底色（tertiarySystemBackground dark）。
  static const Color surfaceHigh = Color(0xFF3A3A3C);

  /// 侧栏底色，比窗口底色略深一档，与内容区拉开层次。
  static const Color sidebar = Color(0xFF232325);

  /// 描边、分隔线。
  static const Color border = Color(0xFF48484A);
  static const Color separator = Color(0xFF3A3A3C);

  /// 强调色（systemBlue dark）。
  static const Color accent = Color(0xFF0A84FF);
  static const Color accentDim = Color(0xFF1F3F66);

  /// 文字层级。
  static const Color text = Color(0xFFF5F5F7);
  static const Color textDim = Color(0xFF98989D);
  static const Color tertiary = Color(0xFF6E6E73);

  /// 语义色（systemRed / systemGreen / systemOrange dark）。
  static const Color danger = Color(0xFFFF453A);
  static const Color success = Color(0xFF30D158);
  static const Color warning = Color(0xFFFF9F0A);

  /// 文件夹图标色（systemOrange）。
  static const Color folder = Color(0xFFFF9F0A);

  /// 半透明白：用于输入框底、hover 底与卡片描边。
  static const Color fill = Color(0x14FFFFFF);
  static const Color fillStrong = Color(0x24FFFFFF);
}

/// 统一字号层级（对齐 Apple HIG 的文本样式梯度）。
///
/// 字体仍是随包分发的 MiSans（覆盖 CJK，Windows / macOS 字形一致）；
/// 系统字体（SF Pro / 苹方）只在缺字时作为兜底。
class PavlText {
  static const TextStyle largeTitle = TextStyle(
    fontFamily: PavlFonts.ui,
    fontVariations: [FontVariation('wght', 640)],
    fontSize: 26,
    fontWeight: FontWeight.w400,
    letterSpacing: -0.2,
    height: 1.2,
  );
  static const TextStyle title1 = TextStyle(
    fontFamily: PavlFonts.ui,
    fontVariations: [FontVariation('wght', 620)],
    fontSize: 21,
    fontWeight: FontWeight.w400,
    letterSpacing: -0.1,
    height: 1.25,
  );
  static const TextStyle title2 = TextStyle(
    fontFamily: PavlFonts.ui,
    fontVariations: [FontVariation('wght', 580)],
    fontSize: 16.5,
    fontWeight: FontWeight.w400,
    height: 1.25,
  );
  static const TextStyle title3 = TextStyle(
    fontFamily: PavlFonts.ui,
    fontVariations: [FontVariation('wght', 560)],
    fontSize: 15,
    fontWeight: FontWeight.w400,
    height: 1.3,
  );
  static const TextStyle headline = TextStyle(
    fontFamily: PavlFonts.ui,
    fontVariations: [FontVariation('wght', 540)],
    fontSize: 13.5,
    fontWeight: FontWeight.w400,
    height: 1.35,
  );
  static const TextStyle body = TextStyle(
    fontFamily: PavlFonts.ui,
    fontVariations: [FontVariation('wght', 430)],
    fontSize: 13.5,
    fontWeight: FontWeight.w400,
    height: 1.4,
  );
  static const TextStyle callout = TextStyle(
    fontFamily: PavlFonts.ui,
    fontVariations: [FontVariation('wght', 400)],
    fontSize: 12.5,
    fontWeight: FontWeight.w400,
    height: 1.45,
  );
  static const TextStyle subheadline = TextStyle(
    fontFamily: PavlFonts.ui,
    fontVariations: [FontVariation('wght', 400)],
    fontSize: 12,
    fontWeight: FontWeight.w400,
    height: 1.4,
  );
  static const TextStyle footnote = TextStyle(
    fontFamily: PavlFonts.ui,
    fontVariations: [FontVariation('wght', 400)],
    fontSize: 11.5,
    fontWeight: FontWeight.w400,
    height: 1.45,
  );
  static const TextStyle caption = TextStyle(
    fontFamily: PavlFonts.ui,
    fontVariations: [FontVariation('wght', 450)],
    fontSize: 12,
    fontWeight: FontWeight.w400,
    letterSpacing: 0.1,
    height: 1.35,
  );
}

/// 统一圆角。
class PavlRadius {
  static const double small = 8;
  static const double control = 10;
  static const double card = 14;
  static const double sheet = 20;
}

/// 全局字体。
///
/// 界面统一使用随包分发的 MiSans VF（见 pubspec.yaml 的 fonts 段），
/// Windows 与 macOS 上字形一致。需要字重层级时由 [PavlText] 的
/// fontVariations（wght 轴）指定真实字重，不用会触发合成粗体的 FontWeight。
///
/// 播放页字幕由 libass 按字幕文件自带的字体绘制，不走这里。
class PavlFonts {
  static const String ui = 'MiSans';

  /// 兜底链仅在字体缺字（如生僻符号、彩色 emoji）时生效，避免落到随机字体。
  ///
  /// 各平台的系统字体族名字不通用：把 Windows 的名字写死在 macOS 上不会报错，
  /// 只是静默地一个都匹配不到，最后仍落到引擎默认字体。因此按平台各给一份。
  static List<String> get fallback {
    if (Platform.isWindows) {
      return const <String>['Microsoft YaHei', 'Segoe UI', 'Arial'];
    }
    if (Platform.isMacOS) {
      return const <String>['PingFang SC', 'Helvetica Neue', 'Helvetica'];
    }
    if (Platform.isAndroid) {
      return const <String>['Noto Sans CJK SC', 'Roboto'];
    }
    if (Platform.isIOS) {
      return const <String>['PingFang SC', 'Helvetica Neue'];
    }
    return const <String>['Noto Sans CJK SC', 'DejaVu Sans'];
  }
}

/// 应用根组件。
class PavlApp extends StatelessWidget {
  const PavlApp({super.key, required this.store});

  final AppStore store;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'PAVL',
      debugShowCheckedModeBanner: false,
      theme: buildPavlTheme(),
      home: HomeScreen(store: store),
    );
  }
}

/// 构建应用主题。
///
/// 独立成函数而不是塞在 [PavlApp.build] 里，是为了让测试能拿到和真实运行
/// 完全一样的主题——端到端测试里如果自己另写一份 ThemeData，测的就不是
/// 用户看到的那套颜色与字体了。
ThemeData buildPavlTheme() {
  // 字体必须在构造函数里给：copyWith 没有 fontFamily 参数，而组件主题
  // （按钮、对话框标题等）的默认文字样式是在构造 ThemeData 时由 textTheme
  // 派生的，事后替换 textTheme 不会回溯到这些派生值。
  final base = ThemeData(
    brightness: Brightness.dark,
    useMaterial3: true,
    fontFamily: PavlFonts.ui,
    fontFamilyFallback: PavlFonts.fallback,
  );
  final scheme = base.colorScheme.copyWith(
    primary: PavlColors.accent,
    onPrimary: Colors.white,
    secondary: PavlColors.accent,
    onSecondary: Colors.white,
    surface: PavlColors.surface,
    onSurface: PavlColors.text,
    surfaceContainerLowest: PavlColors.background,
    surfaceContainerLow: PavlColors.background,
    surfaceContainer: PavlColors.surface,
    surfaceContainerHigh: PavlColors.surface,
    surfaceContainerHighest: PavlColors.surfaceHigh,
    error: PavlColors.danger,
    onError: Colors.white,
    outline: PavlColors.border,
    outlineVariant: PavlColors.separator,
  );
  final textTheme = base.textTheme
      .apply(bodyColor: PavlColors.text, displayColor: PavlColors.text)
      .copyWith(
        displayLarge: PavlText.largeTitle.copyWith(color: PavlColors.text),
        headlineMedium: PavlText.title1.copyWith(color: PavlColors.text),
        headlineSmall: PavlText.title2.copyWith(color: PavlColors.text),
        titleLarge: PavlText.title2.copyWith(color: PavlColors.text),
        titleMedium: PavlText.title3.copyWith(color: PavlColors.text),
        titleSmall: PavlText.headline.copyWith(color: PavlColors.text),
        bodyLarge: PavlText.body.copyWith(color: PavlColors.text),
        bodyMedium: PavlText.callout.copyWith(color: PavlColors.text),
        bodySmall: PavlText.footnote.copyWith(color: PavlColors.textDim),
        labelLarge: PavlText.headline.copyWith(color: PavlColors.text),
        labelMedium: PavlText.subheadline.copyWith(color: PavlColors.text),
        labelSmall: PavlText.caption.copyWith(color: PavlColors.textDim),
      );

  final buttonShape = WidgetStatePropertyAll(
    RoundedRectangleBorder(borderRadius: BorderRadius.circular(PavlRadius.control)),
  );
  const buttonPadding = WidgetStatePropertyAll(
    EdgeInsets.symmetric(horizontal: 16, vertical: 8),
  );
  final buttonText = WidgetStatePropertyAll(
    TextStyle(fontFamily: PavlFonts.ui, fontSize: 13, fontWeight: FontWeight.w400),
  );
  final buttonMinSize = const WidgetStatePropertyAll(Size(0, 36));

  return base.copyWith(
    scaffoldBackgroundColor: PavlColors.background,
    colorScheme: scheme,
    textTheme: textTheme,
    dividerColor: PavlColors.separator,
    splashFactory: NoSplash.splashFactory,
    highlightColor: Colors.transparent,
    hoverColor: const Color(0x0DFFFFFF),
    focusColor: PavlColors.accent.withValues(alpha: 0.22),
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {
        TargetPlatform.android: CupertinoPageTransitionsBuilder(),
        TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
        TargetPlatform.linux: CupertinoPageTransitionsBuilder(),
        TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
        TargetPlatform.windows: CupertinoPageTransitionsBuilder(),
        TargetPlatform.fuchsia: CupertinoPageTransitionsBuilder(),
      },
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: PavlColors.background,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      toolbarHeight: 56,
      titleSpacing: 20,
      iconTheme: const IconThemeData(size: 20, color: PavlColors.text),
      actionsIconTheme: const IconThemeData(size: 20, color: PavlColors.text),
      titleTextStyle: TextStyle(
        fontFamily: PavlFonts.ui,
        fontSize: 16.5,
        fontWeight: FontWeight.w400,
        color: PavlColors.text,
      ),
      actionsPadding: const EdgeInsets.only(right: 12),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: ButtonStyle(
        minimumSize: const WidgetStatePropertyAll(Size(36, 36)),
        padding: const WidgetStatePropertyAll(EdgeInsets.all(8)),
        iconSize: const WidgetStatePropertyAll(20),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
        ),
        foregroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.disabled)
              ? PavlColors.tertiary
              : PavlColors.text,
        ),
        backgroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.hovered)
              ? PavlColors.fill
              : Colors.transparent,
        ),
        overlayColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.pressed)) return PavlColors.fillStrong;
          if (states.contains(WidgetState.hovered)) return PavlColors.fill;
          return Colors.transparent;
        }),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: ButtonStyle(
        minimumSize: buttonMinSize,
        padding: buttonPadding,
        shape: buttonShape,
        textStyle: buttonText,
        elevation: const WidgetStatePropertyAll(0),
        backgroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) {
            return PavlColors.surfaceHigh.withValues(alpha: 0.55);
          }
          if (states.contains(WidgetState.pressed)) {
            return PavlColors.accent.withValues(alpha: 0.8);
          }
          return PavlColors.accent;
        }),
        foregroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.disabled)
              ? PavlColors.tertiary
              : Colors.white,
        ),
        overlayColor: const WidgetStatePropertyAll(Color(0x1FFFFFFF)),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: ButtonStyle(
        minimumSize: buttonMinSize,
        padding: buttonPadding,
        shape: buttonShape,
        textStyle: buttonText,
        elevation: const WidgetStatePropertyAll(0),
        backgroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) return PavlColors.fill;
          if (states.contains(WidgetState.pressed)) return PavlColors.fillStrong;
          if (states.contains(WidgetState.hovered)) return PavlColors.surfaceHigh;
          return PavlColors.fill;
        }),
        foregroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.disabled)
              ? PavlColors.tertiary
              : PavlColors.text,
        ),
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
        side: const WidgetStatePropertyAll(BorderSide.none),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: ButtonStyle(
        minimumSize: const WidgetStatePropertyAll(Size(0, 32)),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        ),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(PavlRadius.small)),
        ),
        textStyle: WidgetStatePropertyAll(
          TextStyle(fontFamily: PavlFonts.ui, fontSize: 13, fontWeight: FontWeight.w400),
        ),
        foregroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.disabled)
              ? PavlColors.tertiary
              : PavlColors.accent,
        ),
        overlayColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.pressed)) {
            return PavlColors.accent.withValues(alpha: 0.18);
          }
          if (states.contains(WidgetState.hovered)) {
            return PavlColors.accent.withValues(alpha: 0.10);
          }
          return Colors.transparent;
        }),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: PavlColors.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(PavlRadius.sheet),
      ),
      titleTextStyle: PavlText.title2.copyWith(color: PavlColors.text),
      contentTextStyle: PavlText.callout.copyWith(color: PavlColors.text),
      actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: PavlColors.fill,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      hintStyle: const TextStyle(fontFamily: PavlFonts.ui, fontSize: 13, color: PavlColors.tertiary),
      labelStyle: const TextStyle(fontFamily: PavlFonts.ui, fontSize: 12.5, color: PavlColors.textDim),
      floatingLabelStyle: const TextStyle(fontFamily: PavlFonts.ui, fontSize: 12, color: PavlColors.textDim),
      prefixIconColor: PavlColors.textDim,
      suffixIconColor: PavlColors.textDim,
      errorStyle: const TextStyle(fontFamily: PavlFonts.ui, fontSize: 11.5, color: PavlColors.danger),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(PavlRadius.control),
        borderSide: BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(PavlRadius.control),
        borderSide: const BorderSide(color: PavlColors.separator),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(PavlRadius.control),
        borderSide: const BorderSide(color: PavlColors.accent, width: 1.6),
      ),
      disabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(PavlRadius.control),
        borderSide: const BorderSide(color: PavlColors.separator),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(PavlRadius.control),
        borderSide: const BorderSide(color: PavlColors.danger),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(PavlRadius.control),
        borderSide: const BorderSide(color: PavlColors.danger, width: 1.6),
      ),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.disabled)
            ? PavlColors.textDim
            : Colors.white,
      ),
      trackColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) {
          return states.contains(WidgetState.disabled)
              ? PavlColors.accent.withValues(alpha: 0.4)
              : PavlColors.accent;
        }
        return PavlColors.surfaceHigh;
      }),
      trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
    ),
    checkboxTheme: CheckboxThemeData(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5)),
      side: WidgetStateBorderSide.resolveWith(
        (states) => BorderSide(
          color: states.contains(WidgetState.selected)
              ? Colors.transparent
              : PavlColors.textDim,
          width: 1.5,
        ),
      ),
      fillColor: WidgetStateProperty.resolveWith((states) {
        if (!states.contains(WidgetState.selected)) return Colors.transparent;
        return states.contains(WidgetState.disabled)
            ? PavlColors.tertiary
            : PavlColors.accent;
      }),
      checkColor: const WidgetStatePropertyAll(Colors.white),
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      visualDensity: VisualDensity.compact,
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: PavlColors.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 12,
      shadowColor: Colors.black.withValues(alpha: 0.45),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: PavlColors.border, width: 0.6),
      ),
      textStyle: PavlText.callout.copyWith(color: PavlColors.text),
      labelTextStyle: WidgetStatePropertyAll(
        PavlText.callout.copyWith(color: PavlColors.text),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: PavlColors.surfaceHigh,
      contentTextStyle: PavlText.callout.copyWith(color: PavlColors.text),
      elevation: 6,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      insetPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
    ),
    tooltipTheme: TooltipThemeData(
      waitDuration: const Duration(milliseconds: 450),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      decoration: BoxDecoration(
        color: PavlColors.surfaceHigh,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: PavlColors.border, width: 0.6),
      ),
      textStyle: TextStyle(
        fontFamily: PavlFonts.ui,
        fontSize: 11.5,
        color: PavlColors.text,
      ),
    ),
    scrollbarTheme: ScrollbarThemeData(
      thickness: const WidgetStatePropertyAll(6),
      radius: const Radius.circular(3),
      crossAxisMargin: 2,
      mainAxisMargin: 2,
      thumbColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.hovered) ||
                states.contains(WidgetState.dragged)
            ? const Color(0x8CFFFFFF)
            : const Color(0x4DFFFFFF),
      ),
    ),
    dividerTheme: const DividerThemeData(
      color: PavlColors.separator,
      thickness: 0.6,
      space: 1,
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(
      color: PavlColors.accent,
      linearTrackColor: PavlColors.fill,
      linearMinHeight: 4,
    ),
    sliderTheme: SliderThemeData(
      trackHeight: 4,
      activeTrackColor: PavlColors.accent,
      inactiveTrackColor: Colors.white.withValues(alpha: 0.18),
      disabledActiveTrackColor: PavlColors.tertiary,
      disabledInactiveTrackColor: Colors.white.withValues(alpha: 0.10),
      thumbColor: Colors.white,
      disabledThumbColor: PavlColors.textDim,
      overlayColor: PavlColors.accent.withValues(alpha: 0.16),
      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
      overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
      trackShape: const RoundedRectSliderTrackShape(),
      tickMarkShape: SliderTickMarkShape.noTickMark,
    ),
    listTileTheme: ListTileThemeData(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16),
      minVerticalPadding: 10,
      iconColor: PavlColors.textDim,
      titleTextStyle: PavlText.body.copyWith(color: PavlColors.text),
      subtitleTextStyle: PavlText.footnote.copyWith(color: PavlColors.textDim),
    ),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: PavlColors.accent,
      selectionColor: PavlColors.accent.withValues(alpha: 0.35),
      selectionHandleColor: PavlColors.accent,
    ),
    cardTheme: CardThemeData(
      color: PavlColors.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(PavlRadius.card),
      ),
    ),
  );
}
