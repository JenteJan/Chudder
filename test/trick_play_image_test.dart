// The scrub preview: sheets of frames, got from the server one by one as the
// scrub reaches them.

import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:chudder/models/items/trick_play_model.dart';
import 'package:chudder/widgets/shared/trick_play_image.dart';

/// Six sheets of four frames of 10 by 10, a second each.
final _film = TrickPlayModel(
  width: 10,
  height: 10,
  tileWidth: 4,
  tileHeight: 1,
  thumbnailCount: 24,
  interval: const Duration(seconds: 1),
  images: [for (var i = 0; i < 6; i++) 'http://server/$i.png'],
);

void main() {
  late List<String> asked;
  late Map<String, Completer<http.Response>> held;
  late http.Response sheet;
  final fetch = TrickPlaySheets.fetch;

  Future<void> prepare(WidgetTester tester) async {
    asked = [];
    held = {};
    TrickPlaySheets.clear();
    final bytes = await tester.runAsync(() async {
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawPaint(Paint()..color = Colors.red);
      final image = await recorder.endRecording().toImage(40, 10);
      return (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
    });
    sheet = http.Response.bytes(bytes!, 200);
    TrickPlaySheets.fetch = (url) {
      final name = url.pathSegments.last;
      asked.add(name);
      return held[name]?.future ?? Future.value(sheet);
    };
    addTearDown(() => TrickPlaySheets.fetch = fetch);
  }

  /// The preview at [second], once what it asked for is in and decoded.
  Future<void> at(WidgetTester tester, int second, {Duration stay = const Duration(milliseconds: 100)}) async {
    await tester.pumpWidget(
      ProviderScope(
        child: TrickPlayImage(_film, position: Duration(seconds: second)),
      ),
    );
    await tester.pump(stay);
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump();
    }
  }

  /// Where on its sheet the frame shown is; null when nothing is.
  double? frame(WidgetTester tester) {
    final paints = find.descendant(of: find.byType(TrickPlayImage), matching: find.byType(CustomPaint));
    if (paints.evaluate().isEmpty) return null;
    return ((tester.widget<CustomPaint>(paints).painter as dynamic).offset as Offset).dx;
  }

  testWidgets('a sheet got before is not downloaded again, also once the preview was gone', (tester) async {
    await prepare(tester);
    await at(tester, 1);
    expect(frame(tester), 10);
    await at(tester, 5);
    await at(tester, 2);
    expect(frame(tester), 20);
    await tester.pumpWidget(const SizedBox());
    await at(tester, 6);
    expect(frame(tester), 20);
    expect(asked, ['0.png', '1.png']);
  });

  testWidgets('a sheet that is only passed is not downloaded', (tester) async {
    await prepare(tester);
    await at(tester, 0);
    for (final second in [4, 8, 12, 16]) {
      await tester.pumpWidget(ProviderScope(child: TrickPlayImage(_film, position: Duration(seconds: second))));
      await tester.pump(const Duration(milliseconds: 30));
    }
    await at(tester, 21);
    expect(asked, ['0.png', '5.png']);
    expect(frame(tester), 10);
  });

  testWidgets('the last frame stays until the next sheet is there', (tester) async {
    await prepare(tester);
    held['1.png'] = Completer();
    await at(tester, 3);
    expect(frame(tester), 30);
    await at(tester, 5);
    expect(frame(tester), 30, reason: 'another frame of the old sheet');
    held['1.png']!.complete(sheet);
    await at(tester, 6);
    expect(frame(tester), 20);
  });

  testWidgets('a sheet that did not come is asked for again', (tester) async {
    await prepare(tester);
    held['0.png'] = Completer()..complete(http.Response('', 503));
    await at(tester, 0);
    expect(frame(tester), isNull);
    held.clear();
    await at(tester, 1);
    expect(asked, ['0.png'], reason: 'a server in trouble is asked at every step');
    await tester.pump(const Duration(seconds: 3));
    await at(tester, 2);
    expect(asked, ['0.png', '0.png']);
    expect(frame(tester), 20);
  });
}
