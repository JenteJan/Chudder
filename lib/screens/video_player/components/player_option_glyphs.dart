import 'package:flutter/material.dart';

import 'package:chudder/screens/video_player/components/stroke_glyph.dart';

/// The ⋯ menu's glyphs, from the design boards (chudder-lab/player-redesign
/// demos): drawn on the Iconsax 24 px grid with its stroke, like
/// [PlayerGlyph], so they sit among the rest of the player's icons. Scale and
/// rotation show their state in the drawing itself, which no icon set has.
enum PlayerOptionIcon {
  subtitles('M3 7a2 2 0 012-2h14a2 2 0 012 2v10a2 2 0 01-2 2H5a2 2 0 01-2-2zM7 13h4M13 13h4M7 16h7'),
  audio('M4 10v4M8 7v10M12 4v16M16 8v8M20 11v2'),
  quality('M4 16a8 8 0 1116 0M12 16l4-5'),
  speed('M4 6l8 6-8 6zM12 6l8 6-8 6z'),
  scaleContain('M3 5h18v14H3zM7 8h10v8H7z'),
  scaleCover('M3 5h18v14H3zM9 9L6.5 7M15 9l2.5-2M9 15l-2.5 2M15 15l2.5 2'),
  scaleFill('M3 5h18v14H3zM7 12h10M9 10l-2 2 2 2M15 10l2 2-2 2'),
  scaleFitWidth('M3 5h18v14H3zM3 12h18M6 10l-3 2 3 2M18 10l3 2-3 2'),
  scaleFitHeight('M3 5h18v14H3zM12 5v14M10 8l2-3 2 3M10 16l2 3 2-3'),
  scaleNone('M3 5h18v14H3zM10 10h4v4h-4z'),
  scaleDown('M3 5h18v14H3zM9 10h6v4H9z'),
  rotate('M20 12a8 8 0 11-2.3-5.7M20 4v4h-4'),
  rotateLocked('M15 10V4a1 1 0 00-1-1H7a1 1 0 00-1 1v16a1 1 0 001 1h7M16 15v-2a2 2 0 014 0v2M15 15h6v5h-6z'),
  deband('M3 16c3-6 6-6 9 0s6 6 9 0'),
  deinterlace('M3 5h18M3 9h18M3 15h18M3 19h18'),
  upscale('M3 14h7v7H3zM14 4h6v6M20 4l-7 7'),
  upscaleSubject('M12 3l2 5 5 2-5 2-2 5-2-5-5-2 5-2z'),
  volume('M4 9h4l5-4v14l-5-4H4zM17 9a4 4 0 010 6'),
  brightness('M12 8a4 4 0 100 8 4 4 0 000-8zM12 2v2M12 20v2M2 12h2M20 12h2'),
  show('M3 5h18v14H3zM8 3v4M16 3v4'),
  info('M12 3a9 9 0 100 18 9 9 0 000-18zM12 11v5M12 8h.01'),
  playlist('M4 6h10M4 12h10M4 18h6M18 14v8M14 18h8'),
  collection('M3 3h8v8H3zM13 3h8v8h-8zM3 13h8v8H3zM17 13v8M13 17h8'),
  stats('M4 20V10M10 20V4M16 20v-7M22 20H2'),
  find('M11 4a7 7 0 100 14 7 7 0 000-14zM20 20l-4-4'),
  addFile('M14 3H6v18h12V7zM14 3v4h4M12 11v6M9 14h6'),
  timing('M12 5a8 8 0 100 16 8 8 0 000-16zM12 9v4l2 2M9 2h6'),
  nightMode('M20 14.5A8 8 0 119.5 4a6.5 6.5 0 0010.5 10.5z'),
  sleep('M18 15.5A7 7 0 118.5 6a5.5 5.5 0 009.5 9.5zM15 3h5l-5 5h5'),
  dialogue('M4 5h16v11H9l-5 4zM8 9h8M8 12h5'),
  chapters('M4 5h16v14H4zM9 5v14M15 5v14'),
  heart('M12 20s-7-4.4-7-10a4 4 0 017-2.6A4 4 0 0119 10c0 5.6-7 10-7 10z'),
  ambient('M7 8h10v8H7zM3 7v10M21 7v10'),
  hdr('M12 3v2M12 19v2M5 12H3M21 12h-2M7 7L5.6 5.6M18.4 18.4L17 17M7 17l-1.4 1.4M18.4 5.6L17 7M12 8a4 4 0 100 8z');

  const PlayerOptionIcon(this.path);

  final String path;

  static PlayerOptionIcon forFit(BoxFit fit) => switch (fit) {
    BoxFit.contain => scaleContain,
    BoxFit.cover => scaleCover,
    BoxFit.fill => scaleFill,
    BoxFit.fitWidth => scaleFitWidth,
    BoxFit.fitHeight => scaleFitHeight,
    BoxFit.none => scaleNone,
    BoxFit.scaleDown => scaleDown,
  };
}

class PlayerOptionGlyph extends StatelessWidget {
  const PlayerOptionGlyph(this.icon, {this.size, this.color, super.key});

  final PlayerOptionIcon icon;
  final double? size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final iconTheme = IconTheme.of(context);
    final dimension = size ?? iconTheme.size ?? 24;
    final colour = color ?? iconTheme.color ?? Theme.of(context).colorScheme.onSurface;
    return StrokeGlyph(icon.path, size: dimension, color: colour);
  }
}
