import 'dart:async';

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/screens/video_player/video_player.dart';
import 'package:chudder/widgets/shared/ambient_blur.dart';

/// The glow behind the player used to crossfade for four seconds, capture,
/// and crossfade again, all film long: a frame at display rate the whole
/// time, paused or not. Now it fades in briefly and waits.
void main() {
  Future<void> letCaptureLand(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
    }
  }

  Widget blur({bool live = true, Object? frameKey}) => MaterialApp(
    home: AmbientBlur(
      live: live,
      frameKey: frameKey,
      child: const ColoredBox(color: Colors.red, child: SizedBox(width: 400, height: 300)),
    ),
  );

  int glows(WidgetTester tester) => tester.widgetList(find.byType(RawImage)).length;

  testWidgets('after a fade nothing is drawn until the next capture is due', (tester) async {
    await tester.pumpWidget(blur());
    await letCaptureLand(tester);
    expect(glows(tester), 1);
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.binding.hasScheduledFrame, isFalse, reason: 'the fade is over: no animation running');

    // At the next capture a second picture fades in over the first, and the
    // first goes once it has.
    await tester.pump(const Duration(seconds: 4));
    await letCaptureLand(tester);
    expect(glows(tester), 2);
    await tester.pump(const Duration(milliseconds: 500));
    expect(glows(tester), 1);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('not live: no captures, except after a seek', (tester) async {
    await tester.pumpWidget(blur(live: false));
    await letCaptureLand(tester);
    await tester.pump(const Duration(milliseconds: 500));
    expect(glows(tester), 1);

    await tester.pump(const Duration(seconds: 20));
    await letCaptureLand(tester);
    expect(glows(tester), 1, reason: 'paused: the picture did not change');

    await tester.pumpWidget(blur(live: false, frameKey: const Duration(minutes: 3)));
    await tester.pump(AmbientBlur.frameSettle);
    await letCaptureLand(tester);
    expect(glows(tester), 2, reason: 'a seek while paused fades in its frame');
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('a seek while a capture is still being taken gets its own capture after it', (tester) async {
    // The first capture has started and is still being taken when the seek's
    // frame has settled.
    final held = Completer<void>();
    var captures = 0;
    AmbientBlur.debugBeforeCapture = () => captures++ == 0 ? held.future : Future.value();
    addTearDown(() => AmbientBlur.debugBeforeCapture = null);
    await tester.pumpWidget(blur(live: false));
    await tester.pumpWidget(blur(live: false, frameKey: const Duration(minutes: 3)));
    await tester.pump(AmbientBlur.frameSettle);
    held.complete();
    await letCaptureLand(tester);
    expect(captures, 2);
    expect(glows(tester), 2, reason: "the seek's frame fades in over the first capture");
    await tester.pump(const Duration(milliseconds: 500));
    expect(glows(tester), 1);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  group('pictureFillsArea', () {
    const window = Size(1920, 1080);

    test('a picture the shape of the window fills it, a wider one does not', () {
      expect(pictureFillsArea(BoxFit.contain, const Size(3840, 2160), window), isTrue);
      expect(pictureFillsArea(BoxFit.contain, const Size(3840, 2158), window), isTrue);
      expect(pictureFillsArea(BoxFit.contain, const Size(1920, 800), window), isFalse);
      expect(pictureFillsArea(BoxFit.contain, const Size(1440, 1080), window), isFalse);
    });

    test('filling the screen always fills it', () {
      expect(pictureFillsArea(BoxFit.cover, const Size(1920, 800), window), isTrue);
      expect(pictureFillsArea(BoxFit.fill, const Size(1440, 1080), window), isTrue);
    });
  });
}
