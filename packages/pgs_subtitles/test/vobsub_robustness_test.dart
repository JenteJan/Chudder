import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pgs_subtitles/pgs_subtitles.dart';

import 'support/vobsub_writer.dart';

/// Four pixels of slot 1 over four of slot 2: with the default colours and
/// alphas, opaque red over half-transparent green.
const _pixels = [1, 1, 1, 1, 2, 2, 2, 2];
final _redOverGreen = [
  for (var i = 0; i < 4; i++) ...[255, 0, 0, 255],
  for (var i = 0; i < 4; i++) ...[0, 136, 0, 136],
];

Uint8List _file(List<int> frame, {List<VobSubTrack> tracks = const [VobSubTrack()], int? duration = 1000}) => matroska(
  tracks: tracks,
  clusters: [(100, blockGroup(tracks.first.number, 0, tracks.first.store(frame), duration: duration))],
);

void main() {
  group('content encodings', () {
    test('zlib on the frames and on the header', () {
      const track = VobSubTrack(encodings: [(0, 3, 0, [])]);
      final set = parseVobSub(_file(spu(_pixels, 4), tracks: [track])).sets.single;
      expect(set.decode().single.rgba, _redOverGreen);
      expect((set.canvasWidth, set.canvasHeight), (720, 480));
    });

    test('header stripping, under zlib, undone highest order first', () {
      final frame = spu(_pixels, 4);
      final track = VobSubTrack(encodings: [(0, 1, 3, frame.sublist(0, 2)), (1, 1, 0, const [])]);
      final set = parseVobSub(_file(frame, tracks: [track])).sets.single;
      expect(set.decode().single.rgba, _redOverGreen);
    });

    test('encryption, or a compression nobody uses, is refused as a format error', () {
      for (final encoding in [(0, 1, -1, <int>[]), (0, 1, 2, <int>[])]) {
        final track = VobSubTrack(encodings: [encoding]);
        expect(() => parseVobSub(_file(spu(_pixels, 4), tracks: [track])), throwsFormatException);
      }
    });

    test('broken zlib data is a format error', () {
      const track = VobSubTrack(encodings: [(0, 1, 0, [])]);
      final file = matroska(
        tracks: [track],
        clusters: [
          (0, simpleBlock(1, 0, [0x78, 0x9c, 0xff, 0xff, 0xff, 0xff])),
        ],
      );
      expect(() => parseVobSub(file), throwsFormatException);
    });
  });

  group('header', () {
    test('no palette: FFmpeg\'s shades of grey', () {
      const track = VobSubTrack(header: 'size: 720x576\n');
      final set = parseVobSub(_file(spu(_pixels, 4), tracks: [track])).sets.single;
      expect((set.canvasWidth, set.canvasHeight), (720, 576));
      // Two visible colours: the first black, the second white.
      expect(set.decode(premultiplied: false).single.rgba, [
        for (var i = 0; i < 4; i++) ...[0, 0, 0, 255],
        for (var i = 0; i < 4; i++) ...[254, 254, 254, 136],
      ]);
    });

    test('a short or broken palette keeps what it has', () {
      const track = VobSubTrack(header: 'size: 720x480\npalette: 000000, ff0000, zz\n');
      final pic = parseVobSub(_file(spu(_pixels, 4), tracks: [track])).sets.single.decode(premultiplied: false).single;
      expect(pic.rgba.sublist(0, 4), [255, 0, 0, 255]);
      // Index 2 was never given: black.
      expect(pic.rgba.sublist(16, 20), [0, 0, 0, 136]);
    });

    test('no size: the DVD frame the pictures fit', () {
      for (final (y, height) in [(400, 480), (500, 576)]) {
        final track = VobSubTrack(header: 'palette: ${List.filled(16, 'ffffff').join(', ')}\n');
        final timeline = parseVobSub(_file(spu(_pixels, 4, y: y), tracks: [track]));
        expect(timeline.canvasSize, (720, height));
      }
    });

    test('a picture past the size widens the canvas for that picture, as mpv does', () {
      const track = VobSubTrack(header: 'size: 720x480\npalette: 000000, ffffff\n');
      final timeline = parseVobSub(_file(spu(_pixels, 4, x: 718, y: 479), tracks: [track]));
      expect(timeline.canvasSize, (722, 481));
    });

    test('other idx lines are ignored', () {
      final track = VobSubTrack(
        header:
            '# VobSub index file, v7\nsize: 720x576\norg: 0, 0\nscale: 100%, 100%\nalpha: 100%\n'
            'smooth: OFF\nfadein/out: 50, 50\nalign: OFF at LEFT TOP\ntime offset: 0\nforced subs: ON\n'
            'palette: 000000, ff0000, 00ff00, ${List.filled(13, '000000').join(', ')}\n'
            'custom colors: OFF, tridx: 0000, colors: 000000, 000000, 000000, 000000\nlangidx: 0\n',
      );
      final set = parseVobSub(_file(spu(_pixels, 4), tracks: [track])).sets.single;
      expect(set.canvasHeight, 576);
      expect(set.decode().single.rgba, _redOverGreen);
    });
  });

  group('tracks and blocks', () {
    test('the first DVD track is read; another track, or a second DVD one, is left alone', () {
      const text = VobSubTrack(number: 1, codec: 'S_TEXT/UTF8', header: '');
      const first = VobSubTrack(number: 2);
      const second = VobSubTrack(number: 3);
      final file = matroska(
        tracks: [text, first, second],
        clusters: [
          (
            0,
            [
              ...simpleBlock(1, 0, [104, 105]),
              ...blockGroup(3, 0, spu(_pixels, 4, x: 300), duration: 500),
              ...blockGroup(2, 0, spu(_pixels, 4, x: 30), duration: 500),
            ],
          ),
        ],
      );
      expect(parseVobSub(file).sets.single.objects.single.x, 30);
    });

    test('no DVD track: nothing to show', () {
      final file = matroska(
        tracks: const [VobSubTrack(codec: 'S_TEXT/UTF8')],
        clusters: [],
      );
      expect(parseVobSub(file).isEmpty, isTrue);
    });

    for (final (lacing, name) in [(1, 'Xiph'), (2, 'fixed'), (3, 'EBML')]) {
      test('$name lacing: every frame is read, the last one at a time wins', () {
        final a = spu(_pixels, 4, x: 20);
        final b = spu(_pixels, 4, x: 40, forced: true);
        // Fixed lacing needs frames of one size; the others get a third.
        final frames = lacing == 2 ? [a, b] : [a, spu(_pixels, 4, x: 60), b];
        final file = matroska(
          clusters: [(0, blockGroup(1, 0, const [], frames: frames, lacing: lacing, duration: 400))],
        );
        final set = parseVobSub(file).sets.single;
        expect(set.objects.single.x, 40);
        expect(set.forced, isTrue);
      });
    }

    test('SimpleBlocks without a stop or a duration last until the next line, five seconds at most', () {
      final open = spu(_pixels, 4, stop: null);
      final file = matroska(
        clusters: [
          (0, [...simpleBlock(1, 0, open), ...simpleBlock(1, 2000, open), ...simpleBlock(1, 12000, open)]),
        ],
      );
      final sets = parseVobSub(file).sets;
      expect(
        [for (final s in sets) (s.start.inMilliseconds, s.end!.inMilliseconds)],
        [(0, 2000), (2000, 7000), (12000, 17000)],
      );
    });

    test('the SPU\'s stop date wins over the block duration, as in FFmpeg', () {
      // 88 dates of 1024/90000 s: 1001 ms.
      final set = parseVobSub(_file(spu(_pixels, 4, stop: 88), duration: 4000)).sets.single;
      expect(set.end! - set.start, const Duration(microseconds: 88 * 1024000 ~/ 90));
      final byDuration = parseVobSub(_file(spu(_pixels, 4, stop: null), duration: 4000)).sets.single;
      expect(byDuration.end! - byDuration.start, const Duration(seconds: 4));
    });

    test('out of order and overlapping lines: in time order, each ended by the next', () {
      final file = matroska(
        clusters: [
          (5000, blockGroup(1, 0, spu(_pixels, 4, x: 3, stop: null), duration: 1000)),
          (
            0,
            [
              ...blockGroup(1, 0, spu(_pixels, 4, x: 1, stop: null), duration: 3000),
              ...blockGroup(1, 1000, spu(_pixels, 4, x: 2, stop: null), duration: 1000),
            ],
          ),
        ],
      );
      final sets = parseVobSub(file).sets;
      expect([for (final s in sets) s.objects.single.x], [1, 2, 3]);
      expect([for (final s in sets) s.end!.inMilliseconds], [1000, 2000, 6000]);
      // Never two on screen: the line from 0 s is gone at 1.5 s.
      final timeline = parseVobSub(file);
      expect(timeline.at(const Duration(milliseconds: 1500))!.objects.single.x, 2);
      expect(timeline.at(const Duration(milliseconds: 2500)), isNull);
    });

    test('an SPU split over two blocks is joined, at the time of its first part', () {
      final whole = spu(_pixels, 4);
      final file = matroska(
        clusters: [
          (0, [...simpleBlock(1, 300, whole.sublist(0, 9)), ...simpleBlock(1, 340, whole.sublist(9))]),
        ],
      );
      final set = parseVobSub(file).sets.single;
      expect(set.start, const Duration(milliseconds: 300));
      expect(set.decode().single.rgba, _redOverGreen);
    });

    test('clusters of unknown size', () {
      final file = matroska(
        unknownClusterSize: true,
        clusters: [
          (0, blockGroup(1, 0, spu(_pixels, 4, x: 1), duration: 500)),
          (1000, blockGroup(1, 0, spu(_pixels, 4, x: 2), duration: 500)),
        ],
      );
      final sets = parseVobSub(file).sets;
      expect([for (final s in sets) (s.start.inMilliseconds, s.objects.single.x)], [(0, 1), (1000, 2)]);
    });
  });

  group('subpictures', () {
    test('odd heights and widths: rows ending mid-byte', () {
      final pixels = [for (var i = 0; i < 5 * 3; i++) (i * 7 + i ~/ 5) % 3 + 1];
      final pic = parseVobSub(_file(spu(pixels, 5, colors: 0x3210, alpha: 0xffff))).sets.single.decode().single;
      expect((pic.width, pic.height), (5, 3));
      const rgb = [
        [0, 0, 0],
        [255, 0, 0],
        [0, 255, 0],
        [0, 0, 255],
      ];
      expect(pic.rgba, [
        for (final p in pixels) ...[...rgb[p], 255],
      ]);
    });

    test('the fill-to-end-of-row code', () {
      final pic = parseVobSub(_file(spu(_pixels, 4, fillLast: true))).sets.single.decode().single;
      expect(pic.rgba, _redOverGreen);
    });

    test('a field that runs out leaves its rows clear, and the other field is still drawn', () {
      // The odd field (row 1) is cut down to nothing: its offset points at
      // the control sequence, which the decoder does not read into.
      final frame = spu(_pixels, 4);
      final controls = frame[2] << 8 | frame[3];
      // Find SET_DSPXA and point the odd field at the last byte of the data.
      for (var i = controls; i < frame.length - 4; i++) {
        if (frame[i] == 6 && frame[i + 1] == 0 && frame[i + 2] == 4) {
          frame[i + 3] = (controls - 1) >> 8;
          frame[i + 4] = (controls - 1) & 255;
        }
      }
      final pic = parseVobSub(_file(frame)).sets.single.decode().single;
      expect(pic.rgba.sublist(0, 16), _redOverGreen.sublist(0, 16));
    });

    test('a fade out to nothing at the stop keeps the picture visible, as FFmpeg', () {
      final frame = spu(
        _pixels,
        4,
        sequences: [
          SpuSequence(0, [
            startDisplay,
            ...setColor(0x0210),
            ...setAlpha(0x08f0),
            ...setArea(10, 5, 4, 2),
            fieldOffsets,
            0xff,
          ]),
          SpuSequence(40, [...setAlpha(0x0440), 0xff]),
          SpuSequence(88, [stopDisplay, ...setAlpha(0), 0xff]),
        ],
      );
      final set = parseVobSub(_file(frame)).sets.single;
      expect(set.decode().single.rgba, _redOverGreen);
      expect(set.end! - set.start, const Duration(microseconds: 88 * 1024000 ~/ 90));
    });

    test('a fade in from nothing takes its first visible alphas', () {
      final frame = spu(
        _pixels,
        4,
        sequences: [
          SpuSequence(0, [
            startDisplay,
            ...setColor(0x0210),
            ...setAlpha(0),
            ...setArea(10, 5, 4, 2),
            fieldOffsets,
            0xff,
          ]),
          SpuSequence(10, [...setAlpha(0x08f0), 0xff]),
          SpuSequence(88, [stopDisplay, 0xff]),
        ],
      );
      expect(parseVobSub(_file(frame)).sets.single.decode().single.rgba, _redOverGreen);
    });

    test('a picture with no visible colour is left out', () {
      expect(parseVobSub(_file(spu(_pixels, 4, alpha: 0))).isEmpty, isTrue);
    });

    test('a forced start stays forced even with a plain start after it', () {
      final frame = spu(
        _pixels,
        4,
        sequences: [
          SpuSequence(0, [
            forcedStartDisplay,
            ...setColor(0x0210),
            ...setAlpha(0x08f0),
            ...setArea(10, 5, 4, 2),
            fieldOffsets,
            0xff,
          ]),
          SpuSequence(9, [startDisplay, 0xff]),
          SpuSequence(88, [stopDisplay, 0xff]),
        ],
      );
      final set = parseVobSub(_file(frame)).sets.single;
      expect(set.forced, isTrue);
      // The last start date counts, as in FFmpeg.
      expect(set.start, const Duration(milliseconds: 100) + const Duration(microseconds: 9 * 1024000 ~/ 90));
    });
  });

  group('placement', () {
    // A DVD's 720x480 frame, the line at the bottom middle.
    const canvas = Size(720, 480);
    const line = Rect.fromLTWH(160, 400, 400, 40);

    test('a 16:9 DVD fills its picture: the canvas is stretched, as mpv does', () {
      const video = Rect.fromLTWH(0, 0, 1920, 1080);
      final placed = pgsPlaceObjects(
        canvas: canvas,
        videoRect: video,
        objects: const [line],
        bounds: video,
        stretch: true,
      );
      expect(placed.single.left, closeTo(160 * 1920 / 720, 1e-9));
      expect(placed.single.top, closeTo(400 * 1080 / 480, 1e-9));
      expect(placed.single.width, closeTo(400 * 1920 / 720, 1e-9));
      // Kept in its own 3:2 shape, the canvas would reach past the picture
      // and the line would land lower.
      final kept = pgsPlaceObjects(canvas: canvas, videoRect: video, objects: const [line], bounds: video);
      expect(kept.single.top, isNot(closeTo(400 * 1080 / 480, 1)));
    });

    test('a 4:3 DVD pillarboxed on a 16:9 screen', () {
      const screen = Rect.fromLTWH(0, 0, 1920, 1080);
      const video = Rect.fromLTWH(240, 0, 1440, 1080);
      final placed = pgsPlaceObjects(
        canvas: canvas,
        videoRect: video,
        objects: const [line],
        bounds: screen,
        stretch: true,
      );
      expect(placed.single.left, closeTo(240 + 160 * 2, 1e-9));
      expect(placed.single.right, closeTo(240 + 560 * 2, 1e-9));
      expect(placed.single.top, closeTo(400 * 2.25, 1e-9));
    });

    test('a 1080p re-encode that kept the DVD subtitles at 720x480', () {
      // Shown in a 1280x720 window: the canvas still covers the picture.
      const video = Rect.fromLTWH(0, 0, 1280, 720);
      final placed = pgsPlaceObjects(
        canvas: canvas,
        videoRect: video,
        objects: const [line],
        bounds: video,
        stretch: true,
      );
      expect(placed.single.bottom, closeTo(440 * 1.5, 1e-9));
      expect(placed.single.center.dx, closeTo(640, 1e-9));
    });

    testWidgets('the view stretches a DVD track and not a Blu-ray one', (tester) async {
      final timeline = parseVobSub(_file(spu(_pixels, 4, x: 360, y: 240)));
      final position = ValueNotifier(const Duration(milliseconds: 200));
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: PgsSubtitleView(
            timeline: timeline,
            position: position,
            decodeInBackground: false,
            videoRect: (_) => const Rect.fromLTWH(0, 0, 1920, 1080),
          ),
        ),
      );
      // Decoding makes real images, which needs real time.
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump();
      final rect = tester.renderObject<RenderPgsSubtitles>(find.byType(PgsSubtitleView)).placedRects().single;
      expect(rect.topLeft, offsetMoreOrLessEquals(const Offset(960, 540)));
      expect(rect.width, closeTo(4 * 1920 / 720, 1e-6));
      expect(rect.height, closeTo(2 * 1080 / 480, 1e-6));
    });
  });

  group('bounds', () {
    test('a two-hour film of 2000 lines: read quickly, decoded only when drawn', () {
      final random = math.Random(1);
      final pixels = [for (var i = 0; i < 360 * 40; i++) random.nextInt(8) == 0 ? 2 : 1];
      final frame = spu(pixels, 360, x: 180, y: 420);
      const zlib = VobSubTrack(encodings: [(0, 1, 0, [])]);
      for (final track in const [VobSubTrack(), zlib]) {
        final file = matroska(
          tracks: [track],
          clusters: [for (var i = 0; i < 2000; i++) (i * 3600, simpleBlock(1, 0, track.store(frame)))],
        );
        final watch = Stopwatch()..start();
        final timeline = parseVobSub(file);
        final parsed = watch.elapsedMilliseconds;
        watch.reset();
        final picture = timeline.sets[1000].decode().single;
        final decoded = watch.elapsedMicroseconds;
        // ignore: avoid_print
        print(
          'VobSub 2000 lines${track.encodings.isEmpty ? '' : ' (zlib)'}: ${file.length} bytes, '
          'parsed in $parsed ms, one line decoded in $decoded us (${picture.rgba.length} bytes RGBA)',
        );
        expect(timeline.sets, hasLength(2000));
        expect(parsed, lessThan(3000));
        // Encoded pictures hold only their own packet, never the whole
        // file (a decode's isolate would copy all of it); nothing was
        // decoded ahead.
        final rle = timeline.sets.first.objects.single.rle;
        expect(rle.buffer.lengthInBytes, lessThan(file.length));
        expect(rle.length, lessThan(pixels.length));
      }
    });

    test('truncated or damaged files are format errors, never crashes', () {
      final file = matroska(
        tracks: const [
          VobSubTrack(encodings: [(0, 1, 0, [])]),
        ],
        clusters: [
          for (var i = 0; i < 4; i++)
            (
              i * 1000,
              blockGroup(1, 0, const VobSubTrack(encodings: [(0, 1, 0, [])]).store(spu(_pixels, 4)), duration: 500),
            ),
        ],
      );
      final random = math.Random(7);
      for (var round = 0; round < 400; round++) {
        final damaged = Uint8List.fromList(file);
        if (round.isEven) {
          for (var i = 0; i < 3; i++) {
            damaged[random.nextInt(damaged.length)] = random.nextInt(256);
          }
        }
        final bytes = round.isOdd ? damaged.sublist(0, random.nextInt(damaged.length)) : damaged;
        try {
          final timeline = parseVobSub(bytes);
          for (final set in timeline.sets) {
            set.decode();
          }
        } on FormatException {
          // Fine: the app hands the track back.
        }
      }
      expect(() => parseVobSub(Uint8List.fromList(List.generate(300, (i) => (i * 37) & 255))), throwsFormatException);
      expect(() => parseVobSub(Uint8List(0)), throwsFormatException);
    });

    test('a zlib frame that inflates far past any SPU is refused before it is all in memory', () {
      const track = VobSubTrack(encodings: [(0, 1, 0, [])]);
      // 64 KiB of zlib standing for 64 MiB.
      final bomb = matroska(
        tracks: const [track],
        clusters: [(0, blockGroup(1, 0, track.store(Uint8List(64 << 20)), duration: 500))],
      );
      expect(bomb.length, lessThan(1 << 20));
      expect(() => parseVobSub(bomb), throwsFormatException);
    });
  });

  group('ends', () {
    test('a stop date of zero is no stop: the block duration ends the line, as in FFmpeg', () {
      final set = parseVobSub(_file(spu(_pixels, 4, stop: 0), duration: 1500)).sets.single;
      expect(set.start, const Duration(milliseconds: 100));
      expect(set.end, const Duration(milliseconds: 1600));
    });

    test('a stop before the start is no end, as in mpv: the line is kept until the next', () {
      final late = spu(
        _pixels,
        4,
        sequences: [
          SpuSequence(90, [
            startDisplay,
            ...setColor(0x0210),
            ...setAlpha(0x08f0),
            ...setArea(10, 5, 4, 2),
            fieldOffsets,
            0xff,
          ]),
          const SpuSequence(10, [stopDisplay, 0xff]),
        ],
      );
      final file = matroska(
        clusters: [(0, simpleBlock(1, 0, late)), (3000, blockGroup(1, 0, spu(_pixels, 4), duration: 500))],
      );
      final sets = parseVobSub(file).sets;
      expect(sets, hasLength(2));
      expect(sets.first.start, Duration(microseconds: 90 * 1024000 ~/ 90));
      expect(sets.first.end, const Duration(seconds: 3));
    });
  });

  // FFmpeg's own decoder against the same files, when asked for with
  // VOBSUB_FFMPEG=1 and an ffmpeg on the PATH.
  group('FFmpeg', () {
    final enabled = Platform.environment['VOBSUB_FFMPEG'] == '1';
    late Directory folder;
    setUp(() => folder = Directory.systemTemp.createTempSync('vobsub_ffmpeg'));
    tearDown(() => folder.deleteSync(recursive: true));

    /// What FFmpeg renders of the first line of [file], over a canvas of
    /// [width] by [height], as straight RGBA.
    Future<Uint8List> ffmpegCanvas(Uint8List file, int width, int height) async {
      final input = File('${folder.path}/in.mks')..writeAsBytesSync(file);
      final result = await Process.run('ffmpeg', [
        '-v', 'error', '-i', input.path, //
        '-filter_complex', "[0:s]format=rgba,select='eq(n,1)'",
        '-frames:v', '1', '-f', 'rawvideo', '-',
      ], stdoutEncoding: null);
      expect(result.exitCode, 0, reason: '${result.stderr}');
      final out = result.stdout as List<int>;
      expect(out.length, width * height * 4);
      return Uint8List.fromList(out);
    }

    Future<void> compare(Uint8List file) async {
      final set = parseVobSub(file).sets.first;
      final pic = set.decode(premultiplied: false).single;
      final canvas = await ffmpegCanvas(file, set.canvasWidth, set.canvasHeight);
      var visible = 0;
      for (var row = 0; row < pic.height; row++) {
        for (var col = 0; col < pic.width; col++) {
          final ours = (row * pic.width + col) * 4;
          final theirs = ((pic.y + row) * set.canvasWidth + pic.x + col) * 4;
          final alpha = pic.rgba[ours + 3];
          expect(canvas[theirs + 3], closeTo(alpha, 1), reason: 'alpha at $col,$row');
          if (alpha > 0) {
            visible++;
            for (var c = 0; c < 3; c++) {
              expect(
                canvas[theirs + c],
                closeTo(pic.rgba[ours + c], 2),
                reason:
                    'colour at $col,$row: FFmpeg ${canvas.sublist(theirs, theirs + 4)}, '
                    'ours ${pic.rgba.sublist(ours, ours + 4)}',
              );
            }
          }
        }
      }
      expect(visible, greaterThan(0));
    }

    final pixels = [for (var i = 0; i < 37 * 9; i++) (i ~/ 3 + i ~/ 37) % 4];

    test('palette, odd size', () => compare(_file(spu(pixels, 37, colors: 0x4321, alpha: 0xf8f4))), skip: !enabled);
    test('zlib', () {
      const track = VobSubTrack(encodings: [(0, 3, 0, [])]);
      return compare(_file(spu(pixels, 37, alpha: 0xfff0), tracks: [track]));
    }, skip: !enabled);
    test('header stripping', () {
      final frame = spu(pixels, 37, alpha: 0xfff0);
      return compare(
        _file(
          frame,
          tracks: [
            VobSubTrack(encodings: [(0, 1, 3, frame.sublist(0, 2))]),
          ],
        ),
      );
    }, skip: !enabled);
    test(
      'no palette',
      () => compare(
        _file(spu(pixels, 37, colors: 0x1213, alpha: 0xff80), tracks: const [VobSubTrack(header: 'size: 720x480\n')]),
      ),
      skip: !enabled,
    );
    test('fade out at the stop', () {
      final frame = spu(
        pixels,
        37,
        sequences: [
          SpuSequence(0, [
            startDisplay,
            ...setColor(0x0210),
            ...setAlpha(0x0ff0),
            ...setArea(10, 5, 37, 9),
            fieldOffsets,
            0xff,
          ]),
          SpuSequence(88, [stopDisplay, ...setAlpha(0), 0xff]),
        ],
      );
      return compare(_file(frame));
    }, skip: !enabled);
  });
}
