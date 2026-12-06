// Saves what a test has on screen as a PNG, with the app's real fonts and
// icons, so the button looks can be checked by eye. Only when asked:
// LOOK_CAPTURE_DIR=<folder> flutter test ... ; otherwise nothing happens.

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/theme/button_look.dart';

final String? _dir = Platform.environment['LOOK_CAPTURE_DIR'];
bool _fontsLoaded = false;

/// Whether captures are wanted this run.
bool get lookCaptureOn => _dir != null;

/// Loads Rubik, the Iconsax sets and Material Icons, so a capture shows the
/// real text and glyphs instead of the test font's boxes. Call before pumping.
Future<void> loadLookCaptureFonts(WidgetTester tester) async {
  if (!lookCaptureOn || _fontsLoaded) return;
  await tester.runAsync(() async {
    Future<void> font(String family, String path) async {
      final file = File(path);
      if (!file.existsSync()) return;
      final loader = FontLoader(family)..addFont(Future.value(ByteData.sublistView(file.readAsBytesSync())));
      await loader.load();
    }

    final pub = '${Platform.environment['LOCALAPPDATA']}/Pub/Cache/hosted/pub.dev/iconsax_plus-1.0.0/fonts';
    await font('Rubik', 'assets/fonts/rubik/Rubik-VariableFont_wght.ttf');
    for (final style in ['Linear', 'Bold', 'Broken']) {
      await font('packages/iconsax_plus/IconsaxPlus$style', '$pub/IconsaxPlus$style.ttf');
    }
    final fvm = '${Platform.environment['USERPROFILE']}/fvm/versions/3.47.9/bin/cache/artifacts/material_fonts';
    await font('MaterialIcons', '$fvm/materialicons-regular.otf');
  });
  _fontsLoaded = true;
}

/// Saves the whole test window as `<name>.png` in LOOK_CAPTURE_DIR.
Future<void> lookCapture(WidgetTester tester, String name) async {
  final dir = _dir;
  if (dir == null) return;
  // Real shadows for the picture: tests draw them as hard black outlines,
  // which read as a black rim round every dialog.
  debugDisableShadows = false;
  _repaintAll(tester);
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  await tester.runAsync(() async {
    final layer = tester.binding.renderViews.first.debugLayer! as OffsetLayer;
    // The root layer already scales by the window's pixel ratio, so its
    // bounds are in physical pixels: a render at a phone's density comes out
    // at the phone's own resolution, not its top-left corner.
    final image = await layer.toImage(Offset.zero & tester.view.physicalSize, pixelRatio: 1);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    Directory(dir).createSync(recursive: true);
    File('$dir/${name.replaceAll(RegExp(r'[^\w.-]+'), '_')}.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
  debugDisableShadows = true;
  _repaintAll(tester);
  await tester.pump();
}

final Map<String, int> _shots = {};

/// Saves a capture named after the running test, prefixed with [area], so
/// every look test leaves one picture per pumped screen.
Future<void> lookCaptureAfter(WidgetTester tester, String area) async {
  if (!lookCaptureOn) return;
  // Named after the look actually on screen, read from the theme, so a test
  // that loops the looks and one forced into a look both sort the same way.
  final look = _lookOnScreen(tester) ?? 'unknown';
  final base = '${look}__${area}__${tester.testDescription}';
  final n = _shots.update(base, (v) => v + 1, ifAbsent: () => 0);
  await lookCapture(tester, n == 0 ? base : '${base}_$n');
}

String? _lookOnScreen(WidgetTester tester) {
  for (final type in [Scaffold, Material]) {
    final found = find.byType(type);
    if (found.evaluate().isEmpty) continue;
    return Theme.of(tester.element(found.first)).extension<ButtonLookData>()?.look.name;
  }
  return null;
}

void _repaintAll(WidgetTester tester) {
  void mark(RenderObject object) {
    object.markNeedsPaint();
    object.visitChildren(mark);
  }

  for (final view in tester.binding.renderViews) {
    mark(view);
  }
}
