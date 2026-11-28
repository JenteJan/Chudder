import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

/// A line glyph on the Iconsax 24 px grid, drawn with the set's stroke: the
/// player's own glyphs ([PlayerGlyph], [PlayerOptionGlyph]) that the icon
/// fonts have no match for.
///
/// The path data is parsed once per glyph for the app's life and painted in
/// the colour of the moment. It was an SVG string built on every build with
/// the colour in it, so every colour change - a spotlight button lighting up,
/// a fade - parsed and cached yet another picture.
class StrokeGlyph extends StatelessWidget {
  const StrokeGlyph(this.data, {required this.size, required this.color, super.key});

  /// SVG path data on a 24 x 24 grid.
  final String data;
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: size,
      child: CustomPaint(painter: _StrokeGlyphPainter(strokeGlyphPath(data), color)),
    );
  }
}

class _StrokeGlyphPainter extends CustomPainter {
  _StrokeGlyphPainter(this.path, this.color);

  final ui.Path path;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (color.a == 0) return;
    canvas.save();
    canvas.scale(size.width / 24, size.height / 24);
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.7
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..isAntiAlias = true,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_StrokeGlyphPainter old) => !identical(old.path, path) || old.color != color;
}

final Map<String, ui.Path> _paths = {};

/// [data] as a path, parsed the first time it is asked for.
ui.Path strokeGlyphPath(String data) => _paths[data] ??= parseGlyphPath(data);

/// A small SVG path-data reader: the commands the glyphs use (M L H V C S Q
/// T A Z, absolute and relative), with SVG's packed numbers and arc flags.
@visibleForTesting
ui.Path parseGlyphPath(String data) {
  final reader = _PathReader(data);
  final path = ui.Path();
  var x = 0.0, y = 0.0;
  var startX = 0.0, startY = 0.0;
  // The last control point, for the smooth curves.
  double? controlX, controlY;
  String? command;
  var last = -1;
  while (true) {
    reader.skipSeparators();
    // Something it cannot read: what came before is the glyph.
    if (reader.done || reader.at == last) break;
    last = reader.at;
    final next = reader.peek;
    if (_isCommand(next)) {
      command = next;
      reader.advance();
    } else if (command == null) {
      break;
    } else if (command == 'M') {
      command = 'L';
    } else if (command == 'm') {
      command = 'l';
    }
    final relative = command.toLowerCase() == command;
    final ox = relative ? x : 0.0, oy = relative ? y : 0.0;
    switch (command.toUpperCase()) {
      case 'M':
        x = ox + reader.number();
        y = oy + reader.number();
        startX = x;
        startY = y;
        path.moveTo(x, y);
        controlX = null;
      case 'L':
        x = ox + reader.number();
        y = oy + reader.number();
        path.lineTo(x, y);
        controlX = null;
      case 'H':
        x = ox + reader.number();
        path.lineTo(x, y);
        controlX = null;
      case 'V':
        y = (relative ? y : 0.0) + reader.number();
        path.lineTo(x, y);
        controlX = null;
      case 'C':
        final x1 = ox + reader.number(), y1 = oy + reader.number();
        final x2 = ox + reader.number(), y2 = oy + reader.number();
        x = ox + reader.number();
        y = oy + reader.number();
        path.cubicTo(x1, y1, x2, y2, x, y);
        controlX = x2;
        controlY = y2;
      case 'S':
        final x1 = controlX == null ? x : 2 * x - controlX;
        final y1 = controlY == null || controlX == null ? y : 2 * y - controlY;
        final x2 = ox + reader.number(), y2 = oy + reader.number();
        x = ox + reader.number();
        y = oy + reader.number();
        path.cubicTo(x1, y1, x2, y2, x, y);
        controlX = x2;
        controlY = y2;
      case 'Q':
        final x1 = ox + reader.number(), y1 = oy + reader.number();
        x = ox + reader.number();
        y = oy + reader.number();
        path.quadraticBezierTo(x1, y1, x, y);
        controlX = x1;
        controlY = y1;
      case 'T':
        final x1 = controlX == null ? x : 2 * x - controlX;
        final y1 = controlY == null || controlX == null ? y : 2 * y - controlY;
        x = ox + reader.number();
        y = oy + reader.number();
        path.quadraticBezierTo(x1, y1, x, y);
        controlX = x1;
        controlY = y1;
      case 'A':
        final rx = reader.number().abs(), ry = reader.number().abs();
        final rotation = reader.number();
        final large = reader.flag();
        final sweep = reader.flag();
        x = ox + reader.number();
        y = oy + reader.number();
        path.arcToPoint(
          Offset(x, y),
          radius: Radius.elliptical(rx, ry),
          rotation: rotation,
          largeArc: large,
          clockwise: sweep,
        );
        controlX = null;
      case 'Z':
        path.close();
        x = startX;
        y = startY;
        controlX = null;
      default:
        return path;
    }
  }
  return path;
}

bool _isCommand(String char) => 'MmLlHhVvCcSsQqTtAaZz'.contains(char);

class _PathReader {
  _PathReader(this.data);

  final String data;
  int _at = 0;

  int get at => _at;
  bool get done => _at >= data.length;
  String get peek => data[_at];
  void advance() => _at++;

  void skipSeparators() {
    while (!done && (peek == ' ' || peek == ',' || peek == '\n' || peek == '\r' || peek == '\t')) {
      _at++;
    }
  }

  /// An arc's flag: a single 0 or 1, which SVG lets run into the next number.
  bool flag() {
    skipSeparators();
    if (done) return false;
    final value = peek == '1';
    _at++;
    return value;
  }

  double number() {
    skipSeparators();
    final start = _at;
    if (!done && (peek == '-' || peek == '+')) _at++;
    var dot = false;
    while (!done) {
      final char = peek;
      if (char == '.') {
        if (dot) break;
        dot = true;
      } else if (char.codeUnitAt(0) < 48 || char.codeUnitAt(0) > 57) {
        break;
      }
      _at++;
    }
    if (!done && (peek == 'e' || peek == 'E')) {
      _at++;
      if (!done && (peek == '-' || peek == '+')) _at++;
      while (!done && peek.codeUnitAt(0) >= 48 && peek.codeUnitAt(0) <= 57) {
        _at++;
      }
    }
    return double.tryParse(data.substring(start, math.max(start, _at))) ?? 0;
  }
}
