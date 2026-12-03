/// Apple Glass（毛玻璃）基础视觉容器：模糊背板 + 半透明渐变 + 镜面细边框。
library;

import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:vsasr_app/src/ui/theme/studio_theme.dart';

class AppleGlassSurface extends StatelessWidget {
  const AppleGlassSurface({
    super.key,
    required this.child,
    this.borderRadius = const BorderRadius.all(Radius.circular(14)),
    this.padding,
    this.margin,
    this.blurSigma = 22.0,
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
      ),
      child: child,
    );

    if (blurSigma > 0) {
      body = ClipRRect(
        borderRadius: borderRadius,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
          child: body,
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

    return MouseRegion(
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
            child: widget.child,
          ),
        ),
      ),
    );
  }
}
