import 'package:flutter/material.dart';

import 'package:flutter_svg/flutter_svg.dart';

import 'package:chudder/util/theme_extensions.dart';

/// A one-colour SVG drawn where an [Icon] would go.
///
/// Reads size, colour and opacity from the surrounding [IconTheme] the same
/// way [Icon] does, so an [IconButton]'s `iconSize` and foreground still apply;
/// [size] and [color] override them. The SVG's own fill is replaced by the
/// tint, so the file only needs the shape.
class SvgIcon extends StatelessWidget {
  final String asset;
  final double? size;
  final Color? color;
  const SvgIcon(this.asset, {this.size, this.color, super.key});

  @override
  Widget build(BuildContext context) {
    final iconTheme = IconTheme.of(context);
    final boxSize = size ?? iconTheme.size ?? 24;
    var tint = color ?? iconTheme.color ?? context.colors.onSurface;
    if (iconTheme.opacity != null && iconTheme.opacity != 1.0) {
      tint = tint.withValues(alpha: tint.a * iconTheme.opacity!);
    }
    return SvgPicture.asset(
      asset,
      width: boxSize,
      height: boxSize,
      colorFilter: ColorFilter.mode(tint, BlendMode.srcIn),
    );
  }
}
