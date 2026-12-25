// The poster maze screensaver: the maze it carves is a perfect one (every
// cell reachable, exactly one way between any two), the walk through it
// never enters a wall, and the raycaster paints at any size, with or without
// its posters, in a few milliseconds a frame.

import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/widgets/screensaver/poster_maze.dart';

void main() {
  group('Maze.generate', () {
    for (final (width, height) in [(1, 1), (2, 3), (8, 8), (13, 7), (30, 30)]) {
      test('a perfect $width x $height maze', () {
        for (var seed = 0; seed < 20; seed++) {
          final maze = Maze.generate(width, height, math.Random(seed));
          var passages = 0;
          for (var y = 0; y < height; y++) {
            for (var x = 0; x < width; x++) {
              if (maze.openEast(x, y)) passages++;
              if (maze.openSouth(x, y)) passages++;
            }
          }
          final distance = maze.distancesFrom(0);
          expect(distance.where((d) => d < 0), isEmpty, reason: 'every cell reachable (seed $seed)');
          // Connected with one passage fewer than cells: a tree, so no loops.
          expect(passages, maze.cellCount - 1, reason: 'no loops (seed $seed)');
        }
      });
    }

    test('the blocks agree with the passages', () {
      final maze = Maze.generate(6, 5, math.Random(3));
      for (var y = 0; y < maze.height; y++) {
        for (var x = 0; x < maze.width; x++) {
          expect(maze.solid(x * 2 + 1, y * 2 + 1), isFalse);
          expect(maze.solid(x * 2 + 2, y * 2 + 1), !maze.openEast(x, y));
          expect(maze.solid(x * 2 + 1, y * 2 + 2), !maze.openSouth(x, y));
        }
      }
      for (var b = 0; b < maze.blocksWide; b++) {
        expect(maze.solid(b, 0) && maze.solid(b, maze.blocksHigh - 1), isTrue, reason: 'closed all round');
      }
    });
  });

  test('the walk stays in the corridors and goes on to new mazes', () {
    final walker = MazeWalker(random: math.Random(7), cellsWide: 5, cellsHigh: 5);
    // Ten minutes at thirty frames a second.
    for (var frame = 0; frame < 30 * 600; frame++) {
      walker.step(1 / 30);
      expect(walker.maze.solid(walker.x.floor(), walker.y.floor()), isFalse, reason: 'inside a wall at $frame');
    }
    expect(walker.mazes, greaterThan(3), reason: 'reaches the end and starts again');
  });

  testWidgets('asks for a frame when a step is due and not at every vsync, and for none out of sight', (tester) async {
    Future<void> pump({required bool seen}) => tester.pumpWidget(
      ProviderScope(
        overrides: [posterMazeArtProvider.overrideWith((ref) async => [])],
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: TickerMode(
            enabled: seen,
            child: PosterMaze(random: math.Random(1)),
          ),
        ),
      ),
    );
    await pump(seen: true);
    await tester.pump(const Duration(milliseconds: 100));

    // A second of a sixty times a second screen, on which a frame is drawn
    // only where one was asked for.
    Future<int> framesInASecond() async {
      var frames = 0;
      for (var vsync = 0; vsync < 60; vsync++) {
        await tester.binding.delayed(const Duration(microseconds: 16667));
        if (!tester.binding.hasScheduledFrame) continue;
        frames++;
        await tester.pump();
      }
      return frames;
    }

    expect(await framesInASecond(), inInclusiveRange(28, 31));

    await pump(seen: false);
    await tester.pump();
    expect(await framesInASecond(), 0);

    await pump(seen: true);
    expect(await framesInASecond(), inInclusiveRange(28, 31));
    await tester.pumpWidget(const SizedBox());
  });

  group('PosterMazePainter', () {
    late List<ui.Image?> posters;

    setUpAll(() async {
      posters = [
        for (var i = 0; i < 12; i++) await _poster(Color.fromARGB(255, 40 + i * 17, 200 - i * 13, 90 + i * 11)),
      ];
    });

    for (final size in const [Size(320, 180), Size(412, 915), Size(1600, 900), Size(1920, 1080), Size(1, 1)]) {
      test('paints at ${size.width.toInt()}x${size.height.toInt()}', () {
        final walker = MazeWalker(random: math.Random(1));
        for (final set in [
          posters,
          <ui.Image?>[],
          List<ui.Image?>.filled(12, null),
          [...posters.take(5), null],
        ]) {
          for (var frame = 0; frame < 20; frame++) {
            walker.step(0.2);
            _record(PosterMazePainter(walker: walker, posters: set), size);
          }
        }
      });
    }

    test('a frame costs little to record', () {
      final walker = MazeWalker(random: math.Random(2));
      final painter = PosterMazePainter(walker: walker, posters: posters);
      const size = Size(1920, 1080);
      for (var i = 0; i < 30; i++) {
        walker.step(1 / 30);
        _record(painter, size);
      }
      const frames = 300;
      final watch = Stopwatch()..start();
      for (var i = 0; i < frames; i++) {
        walker.step(1 / 30);
        _record(painter, size);
      }
      watch.stop();
      final perFrame = watch.elapsedMicroseconds / frames;
      // ignore: avoid_print
      print('poster maze: ${(perFrame / 1000).toStringAsFixed(2)} ms a frame to step and record at 1920x1080');
      expect(perFrame, lessThan(8000), reason: 'well under a 30 fps frame on a desktop');
    });

    test('renders to a picture', () async {
      // With POSTER_MAZE_PNG set, writes a frame there to look at.
      final out = Platform.environment['POSTER_MAZE_PNG'];
      final walker = MazeWalker(random: math.Random(4));
      for (var i = 0; i < 40; i++) {
        walker.step(0.1);
      }
      const size = Size(640, 360);
      final recorder = ui.PictureRecorder();
      PosterMazePainter(walker: walker, posters: posters).paint(Canvas(recorder), size);
      final image = await recorder.endRecording().toImage(size.width.toInt(), size.height.toInt());
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      expect(bytes, isNotNull);
      if (out != null && out.isNotEmpty) File(out).writeAsBytesSync(bytes!.buffer.asUint8List());
    });
  });
}

void _record(PosterMazePainter painter, Size size) {
  final recorder = ui.PictureRecorder();
  painter.paint(Canvas(recorder), size);
  recorder.endRecording().dispose();
}

/// A stand-in poster, 2:3 at the size the maze decodes them: a colour, with
/// a light band at the top and an arrow pointing right, so a mirrored or
/// upside-down wall shows.
Future<ui.Image> _poster(Color color) async {
  const w = 170.0, h = 256.0;
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(const Rect.fromLTWH(0, 0, w, h), Paint()..color = color);
  canvas.drawRect(const Rect.fromLTWH(0, 0, w, 40), Paint()..color = Colors.white70);
  canvas.drawPath(
    Path()
      ..moveTo(30, 110)
      ..lineTo(140, 150)
      ..lineTo(30, 190)
      ..close(),
    Paint()..color = Colors.black,
  );
  return recorder.endRecording().toImage(w.toInt(), h.toInt());
}
