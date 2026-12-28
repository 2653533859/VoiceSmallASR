/// Apple Glass（毛玻璃）基础视觉容器：模糊背板 + 半透明渐变 + 镜面细边框。
library;

import 'dart:ui';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:vsasr_app/src/ui/theme/studio_theme.dart';

class AppleGlassSurface extends StatelessWidget {
  const AppleGlassSurface({
    super.key,
    required this.child,
    this.borderRadius = const BorderRadius.all(Radius.circular(14)),
    this.padding,
    this.margin,
    this.blurSigma = 0.0,
    this.elevated = false,
    this.border,
  });

  final Widget child;
  final BorderRadius borderRadius;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;
  final double blurSigma;
  final bool elevated;
  final BoxBorder? border;

  @override
  Widget build(BuildContext context) {
    final bool isDark = Theme.of(context).brightness == Brightness.dark;
    final Color fill = elevated
        ? StudioColors.glassElevated
        : StudioColors.glassSurface;
    final BoxBorder resolvedBorder =
        border ?? Border.all(color: StudioColors.glassBorder, width: 0.8);

    Widget body = Container(
      padding: padding,
      decoration: BoxDecoration(
        borderRadius: borderRadius,
        border: resolvedBorder,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[
            StudioColors.glassHighlight,
            fill,
          ],
        ),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.22 : 0.06),
            blurRadius: elevated ? 18 : 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: child,
    );

    if (blurSigma > 0) {
      final double effectiveSigma = blurSigma.clamp(0.0, 12.0);
      body = RepaintBoundary(
        child: ClipRRect(
          borderRadius: borderRadius,
          child: BackdropFilter(
            filter: ImageFilter.blur(
              sigmaX: effectiveSigma,
              sigmaY: effectiveSigma,
            ),
            child: body,
          ),
        ),
      );
    }

    if (margin != null) {
      body = Padding(padding: margin!, child: body);
    }
    return body;
  }
}

/// Apple 风格交互容器：悬停微亮 + 按下微缩（0.97），无 Material 水波纹。
class AppleInteractiveSurface extends StatefulWidget {
  const AppleInteractiveSurface({
    super.key,
    required this.child,
    this.onTap,
    this.onSecondaryTapDown,
    this.onLongPressStart,
    this.borderRadius = const BorderRadius.all(Radius.circular(8)),
    this.padding,
    this.selected = false,
    this.pressedScale = 0.97,
    this.hoverColor,
    this.selectedColor,
    this.border,
    this.selectedBorder,
  });

  final Widget child;
  final VoidCallback? onTap;
  final GestureTapDownCallback? onSecondaryTapDown;
  final GestureLongPressStartCallback? onLongPressStart;
  final BorderRadius borderRadius;
  final EdgeInsetsGeometry? padding;
  final bool selected;
  final double pressedScale;
  final Color? hoverColor;
  final Color? selectedColor;
  final BoxBorder? border;
  final BoxBorder? selectedBorder;

  @override
  State<AppleInteractiveSurface> createState() =>
      _AppleInteractiveSurfaceState();
}

class _AppleInteractiveSurfaceState extends State<AppleInteractiveSurface> {
  bool _hovered = false;
  bool _pressed = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final bool enabled = widget.onTap != null;
    final Color bgColor = widget.selected
        ? (widget.selectedColor ?? StudioColors.primaryFocus)
        : (_hovered && enabled
            ? (widget.hoverColor ?? StudioColors.glassHighlight)
            : Colors.transparent);
    final BoxBorder? activeBorder = widget.selected
        ? (widget.selectedBorder ??
            Border.all(color: StudioColors.primaryWash, width: 0.8))
        : (_hovered && enabled
            ? (widget.border ??
                Border.all(color: StudioColors.glassBorder, width: 0.8))
            : widget.border);

    final surface = MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() {
        _hovered = false;
        _pressed = false;
      }),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        onTapDown: enabled ? (_) => setState(() => _pressed = true) : null,
        onTapUp: enabled ? (_) => setState(() => _pressed = false) : null,
        onTapCancel: enabled ? () => setState(() => _pressed = false) : null,
        onSecondaryTapDown: widget.onSecondaryTapDown,
        onLongPressStart: widget.onLongPressStart,
        child: AnimatedScale(
          scale: _pressed && enabled ? widget.pressedScale : 1.0,
          duration: const Duration(milliseconds: 110),
          curve: Curves.easeOutCubic,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            curve: Curves.easeOutCubic,
            padding: widget.padding,
            decoration: BoxDecoration(
              color: bgColor,
              borderRadius: widget.borderRadius,
              border: activeBorder,
            ),
            foregroundDecoration: _focused && enabled
                ? BoxDecoration(
                    borderRadius: widget.borderRadius,
                    border: Border.all(
                      color: bgColor == StudioColors.primary
                          ? StudioColors.onPrimary
                          : StudioColors.primary,
                      width: 2,
                    ),
                  )
                : null,
            child: widget.child,
          ),
        ),
      ),
    );
    if (!enabled) return surface;
    return Semantics(
      button: true,
      selected: widget.selected ? true : null,
      child: FocusableActionDetector(
        onShowFocusHighlight: (value) => setState(() => _focused = value),
        shortcuts: const {
          SingleActivator(LogicalKeyboardKey.enter, includeRepeats: false):
              ActivateIntent(),
          SingleActivator(
            LogicalKeyboardKey.numpadEnter,
            includeRepeats: false,
          ): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.space, includeRepeats: false):
              ActivateIntent(),
        },
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              widget.onTap?.call();
              return null;
            },
          ),
        },
        child: surface,
      ),
    );
  }
}

/// Apple 风格统一下拉选择器：圆角玻璃胶囊外壳 + 14px 圆角弹出菜单。
class AppleDropdown<T> extends StatelessWidget {
  const AppleDropdown({
    super.key,
    this.dropdownKey,
    this.isExpanded = false,
    required this.value,
    required this.items,
    required this.onChanged,
    this.height = 32,
  });

  final Key? dropdownKey;
  final bool isExpanded;
  final T? value;
  final List<DropdownMenuItem<T>> items;
  final ValueChanged<T?>? onChanged;
  final double height;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: height,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: StudioColors.glassSurface,
        borderRadius: BorderRadius.circular(StudioRadius.md),
        border: Border.all(color: StudioColors.glassBorder, width: 0.8),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          key: dropdownKey,
          value: value,
          isExpanded: isExpanded,
          isDense: true,
          borderRadius: BorderRadius.circular(StudioRadius.lg),
          dropdownColor: StudioColors.chromeCard,
          elevation: 10,
          icon: Padding(
            padding: const EdgeInsets.only(left: 4),
            child: Icon(
              CupertinoIcons.chevron_up_chevron_down,
              size: 13,
              color: StudioColors.warmTextTertiary,
            ),
          ),
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w500,
            color: StudioColors.textPrimary,
          ),
          items: items,
          onChanged: onChanged,
        ),
      ),
    );
  }
}
