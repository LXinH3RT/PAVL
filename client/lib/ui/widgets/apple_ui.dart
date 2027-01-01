/// Apple 风格（macOS / HIG）通用界面组件。
///
/// 统一了分组卡片、分组列表、小节标题、开关行、空状态与播放器玻璃面板，
/// 各页面只拼装这些组件，避免每页各写一套圆角、字号与间距。
library;

import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../app.dart';

/// 页面内容的最大宽度：宽屏下列表居中，不无限拉长。
const double kPavlContentMaxWidth = 860;

/// 页面左右留白。
const EdgeInsets kPavlPagePadding = EdgeInsets.fromLTRB(20, 8, 20, 24);

/// 统一的输入框装饰：圆角填充框 + 细描边。
///
/// 不放进 ThemeData.inputDecorationTheme：该主题的构造签名在 Flutter
/// 3.27 与 3.33+ 之间不兼容（数据类拆分），全部输入框共用这里一份，
/// 跨版本渲染一致。
InputDecoration pavlInputDecoration({
  String? hintText,
  TextStyle? hintStyle,
  Widget? prefixIcon,
  BoxConstraints? prefixIconConstraints,
  Widget? suffixIcon,
  BoxConstraints? suffixIconConstraints,
  String? errorText,
  int? errorMaxLines,
  String? counterText,
}) {
  OutlineInputBorder border(Color color, [double width = 1]) => OutlineInputBorder(
        borderRadius: BorderRadius.circular(PavlRadius.control),
        borderSide: BorderSide(color: color, width: width),
      );
  return InputDecoration(
    isDense: true,
    filled: true,
    fillColor: PavlColors.fill,
    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
    hintText: hintText,
    hintStyle: hintStyle ?? PavlText.callout.copyWith(color: PavlColors.tertiary),
    prefixIcon: prefixIcon,
    prefixIconConstraints: prefixIconConstraints,
    prefixIconColor: PavlColors.textDim,
    suffixIcon: suffixIcon,
    suffixIconConstraints: suffixIconConstraints,
    suffixIconColor: PavlColors.textDim,
    errorText: errorText,
    errorMaxLines: errorMaxLines,
    errorStyle: PavlText.footnote.copyWith(color: PavlColors.danger),
    counterText: counterText,
    border: border(Colors.transparent, 0),
    enabledBorder: border(PavlColors.separator),
    focusedBorder: border(PavlColors.accent, 1.6),
    disabledBorder: border(PavlColors.separator),
    errorBorder: border(PavlColors.danger),
    focusedErrorBorder: border(PavlColors.danger, 1.6),
  );
}

/// 圆角卡片：统一底色、描边与裁剪。
class PavlCard extends StatelessWidget {
  const PavlCard({
    super.key,
    required this.child,
    this.padding = EdgeInsets.zero,
    this.margin = EdgeInsets.zero,
    this.radius = PavlRadius.card,
    this.color,
    this.clip = true,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry margin;
  final double radius;
  final Color? color;
  final bool clip;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: margin,
      padding: padding,
      clipBehavior: clip ? Clip.antiAlias : Clip.none,
      decoration: BoxDecoration(
        color: color ?? PavlColors.surface,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: const Color(0x0FFFFFFF), width: 0.6),
      ),
      child: child,
    );
  }
}

/// 分组列表：卡片内相邻行之间自动插一条内缩的细分隔线。
class PavlGroup extends StatelessWidget {
  const PavlGroup({
    super.key,
    required this.children,
    this.dividerIndent = 52,
    this.margin = EdgeInsets.zero,
  });

  final List<Widget> children;
  final double dividerIndent;
  final EdgeInsetsGeometry margin;

  @override
  Widget build(BuildContext context) {
    return PavlCard(
      margin: margin,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0)
              Divider(
                height: 1,
                thickness: 0.6,
                indent: dividerIndent,
                color: PavlColors.separator,
              ),
            children[i],
          ],
        ],
      ),
    );
  }
}

/// 小节标题：分组卡片上方的灰色小标题。
class PavlSectionHeader extends StatelessWidget {
  const PavlSectionHeader(
    this.title, {
    super.key,
    this.padding = const EdgeInsets.fromLTRB(4, 18, 4, 8),
    this.infoText,
    this.infoWarn = false,
  });

  final String title;
  final EdgeInsetsGeometry padding;

  /// 隐藏的小节说明：非空时标题后显示 ⓘ / ⚠，点按弹出。
  final String? infoText;
  final bool infoWarn;

  @override
  Widget build(BuildContext context) {
    final text = Text(
      title,
      style: PavlText.subheadline.copyWith(
        color: PavlColors.textDim,
        fontWeight: FontWeight.w400,
      ),
    );
    return Padding(
      padding: padding,
      child: infoText == null
          ? text
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(child: text),
                const SizedBox(width: 2),
                PavlInfoButton(
                  title: title,
                  message: infoText!,
                  warn: infoWarn,
                ),
              ],
            ),
    );
  }
}

/// 说明小字：分组卡片下方的脚注。
class PavlFootnote extends StatelessWidget {
  const PavlFootnote(this.text, {super.key, this.color, this.padding});

  final String text;
  final Color? color;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: padding ?? const EdgeInsets.fromLTRB(4, 7, 4, 0),
      child: Text(
        text,
        style: PavlText.footnote.copyWith(
          color: color ?? PavlColors.textDim,
          height: 1.5,
        ),
      ),
    );
  }
}

/// 隐藏说明的图标按钮：带圆圈的 ？或 ！，点按弹出完整说明。
///
/// 界面上不再直接铺说明小字，把完整内容传给 [message] 即可。图标必须
/// 是独立的常量 Icon 字面量，见 [_InfoGlyph] 的说明。
class PavlInfoButton extends StatelessWidget {
  const PavlInfoButton({
    super.key,
    required this.title,
    required this.message,
    this.warn = false,
  });

  /// 弹窗标题，通常填所在行或小节的标题。
  final String title;

  /// 被隐藏的完整说明。
  final String message;

  /// true 时用带圆圈的 ！（注意事项），否则用带圆圈的 ？（补充说明）。
  final bool warn;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: message,
      triggerMode: TooltipTriggerMode.tap,
      child: InkWell(
        onTap: () => showInfoDialog(context, title: title, message: message),
        borderRadius: BorderRadius.circular(9),
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: SizedBox(
            width: 30,
            height: 22,
            child: Center(child: _InfoGlyph(warn: warn)),
          ),
        ),
      ),
    );
  }
}

/// 统一的说明弹窗：标题 + 正文 + 「好」。
Future<void> showInfoDialog(
  BuildContext context, {
  required String title,
  required String message,
}) {
  return showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Text(
          message,
          style: PavlText.callout.copyWith(
            color: PavlColors.text,
            height: 1.55,
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('好'),
        ),
      ],
    ),
  );
}

/// 开关行：左侧标题，右侧 Apple 风格开关。
///
/// 说明文字不直接显示在行内：传入 [infoText] 后，标题旁会出现一个
/// 带圆圈的 ？（[infoWarn] 为真时是带圆圈的 ！），点按弹出完整说明。
class PavlSwitchRow extends StatelessWidget {
  const PavlSwitchRow({
    super.key,
    required this.title,
    this.infoText,
    this.infoWarn = false,
    required this.value,
    required this.onChanged,
  });

  final String title;

  /// 隐藏的说明文字：非空时行内显示 ⓘ / ！图标，点按弹出。
  final String? infoText;

  /// true 时用带圆圈的 ！（注意事项），否则用带圆圈的 ？（补充说明）。
  final bool infoWarn;

  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final enabled = onChanged != null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 11, 14, 11),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Text(
              title,
              style: PavlText.body.copyWith(
                fontWeight: FontWeight.w400,
                color: enabled ? PavlColors.text : PavlColors.textDim,
              ),
            ),
          ),
          if (infoText != null) ...[
            const SizedBox(width: 2),
            PavlInfoButton(title: title, message: infoText!, warn: infoWarn),
          ],
          const SizedBox(width: 8),
          SizedBox(
            width: 42,
            height: 26,
            child: FittedBox(
              fit: BoxFit.contain,
              child: CupertinoSwitch(
                value: value,
                onChanged: onChanged,
                activeTrackColor: enabled
                    ? PavlColors.accent
                    : PavlColors.accent.withValues(alpha: 0.4),
                inactiveTrackColor: PavlColors.surfaceHigh,
              ),
            ),
          ),
        ],
      ),
    );
  }

}

/// 行内的说明图标：带圆圈的 ？ 或带圆圈的 ！。
class _InfoGlyph extends StatelessWidget {
  const _InfoGlyph({required this.warn});

  final bool warn;

  @override
  Widget build(BuildContext context) {
    // 图标必须是独立的常量字面量：使用「非 const 的三元选择」时，
    // release 构建的图标 tree-shake 无法识别 help_outline，会把它从
    // 打包的 MaterialIcons 字体里裁掉，界面上只剩一片空白。
    if (warn) {
      return const Icon(Icons.error_outline, size: 15, color: PavlColors.warning);
    }
    return const Icon(Icons.help_outline, size: 15, color: PavlColors.textDim);
  }
}

/// 复选行：左侧 Apple 复选圈，右侧文字。
class PavlCheckRow extends StatelessWidget {
  const PavlCheckRow({
    super.key,
    required this.title,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final enabled = onChanged != null;
    return InkWell(
      onTap: enabled ? () => onChanged!(!value) : null,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
        child: Row(
          children: [
            SizedBox(
              width: 22,
              height: 22,
              child: FittedBox(
                fit: BoxFit.contain,
                child: CupertinoCheckbox(
                  value: value,
                  onChanged: onChanged == null
                      ? null
                      : (checked) => onChanged!(checked ?? false),
                  activeColor: PavlColors.accent,
                  checkColor: Colors.white,
                  side: BorderSide(
                    color: enabled ? PavlColors.textDim : PavlColors.tertiary,
                    width: 1.5,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(5),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                title,
                style: PavlText.body.copyWith(
                  color: enabled ? PavlColors.text : PavlColors.textDim,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 空状态 / 错误状态：圆角图标底板 + 标题 + 说明 + 操作按钮。
class PavlEmptyState extends StatelessWidget {
  const PavlEmptyState({
    super.key,
    required this.icon,
    required this.title,
    this.message,
    this.actionLabel,
    this.onAction,
    this.actionIcon,
    this.secondaryActionLabel,
    this.onSecondaryAction,
  });

  final IconData icon;
  final String title;
  final String? message;
  final String? actionLabel;
  final VoidCallback? onAction;
  final IconData? actionIcon;

  /// 第二个（次要）操作按钮，比如错误页里的「返回首页」。
  final String? secondaryActionLabel;
  final VoidCallback? onSecondaryAction;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 64,
                height: 64,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: PavlColors.fill,
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Icon(icon, size: 28, color: PavlColors.textDim),
              ),
              const SizedBox(height: 16),
              Text(
                title,
                textAlign: TextAlign.center,
                style: PavlText.title3.copyWith(color: PavlColors.text),
              ),
              if (message != null) ...[
                const SizedBox(height: 6),
                Text(
                  message!,
                  textAlign: TextAlign.center,
                  style: PavlText.footnote.copyWith(
                    color: PavlColors.textDim,
                    height: 1.5,
                  ),
                ),
              ],
              if (actionLabel != null) ...[
                const SizedBox(height: 18),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (actionIcon != null)
                      FilledButton.icon(
                        onPressed: onAction,
                        icon: Icon(actionIcon, size: 16),
                        label: Text(actionLabel!),
                      )
                    else
                      FilledButton(
                        onPressed: onAction,
                        child: Text(actionLabel!),
                      ),
                    if (secondaryActionLabel != null) ...[
                      const SizedBox(width: 10),
                      OutlinedButton(
                        onPressed: onSecondaryAction,
                        child: Text(secondaryActionLabel!),
                      ),
                    ],
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 播放器用的半透明玻璃面板（模糊 + 半透明底 + 细白描边）。
class PavlGlass extends StatelessWidget {
  const PavlGlass({
    super.key,
    required this.child,
    this.radius = 20,
    this.padding = EdgeInsets.zero,
    this.margin = EdgeInsets.zero,
    this.color = const Color(0x662C2C2E),
    this.blur = 22,
  });

  final Widget child;
  final double radius;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry margin;
  final Color color;
  final double blur;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: margin,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: blur, sigmaY: blur),
          child: Container(
            padding: padding,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(radius),
              border: Border.all(color: const Color(0x1FFFFFFF), width: 0.8),
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// 播放器顶栏上的玻璃圆形图标按钮。
class PavlGlassIconButton extends StatelessWidget {
  const PavlGlassIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.size = 18,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final double size;

  @override
  Widget build(BuildContext context) {
    return PavlGlass(
      radius: 18,
      color: const Color(0x80000000),
      blur: 16,
      child: SizedBox(
        width: 36,
        height: 36,
        child: IconButton(
          tooltip: tooltip,
          onPressed: onPressed,
          style: IconButton.styleFrom(
            foregroundColor: Colors.white,
            disabledForegroundColor: Colors.white38,
            backgroundColor: Colors.transparent,
            minimumSize: const Size(36, 36),
            padding: EdgeInsets.zero,
            shape: const CircleBorder(),
            overlayColor: const Color(0x1FFFFFFF),
          ),
          iconSize: size,
          icon: Icon(icon),
        ),
      ),
    );
  }
}
