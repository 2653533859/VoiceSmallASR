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
