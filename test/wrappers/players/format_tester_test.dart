// The test that finds out what a device plays, against a receiver that plays
// some of it, some without a picture and some without a sound.

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/profiles/format_choices.dart';
import 'package:chudder/wrappers/players/cast/cast_media_link.dart';
import 'package:chudder/wrappers/players/cast/cast_media_player.dart';
import 'package:chudder/wrappers/players/format_tester.dart';

import '../../support/fake_cast_receiver.dart';

/// The clips themselves: one that a device never got is not one it refused.
class _Files extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async => ByteData.sublistView(await File(key).readAsBytes());
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // The binding answers every request with a 400.
  HttpOverrides.global = null;

  /// [judge] by clip name; [heard] whether its tone comes out.
  (FormatTester, FakeCastReceiver) device(CastVerdict Function(String clip) judge, bool Function(String clip) heard) {
    late FormatTester tester;
    String clip() => tester.current?.name ?? 'h264';
    final receiver = FakeCastReceiver(judge: (_) => judge(clip()));
    tester = FormatTester(
      open: (streams, onEnded) async => CastMediaPlayer(
        MessageCastMediaLink(receiver),
        'TV',
        deviceHost: '127.0.0.1',
        streamBuilder: streams,
        onSessionEnded: onEnded,
      ),
      assets: _Files(),
    )..enough = const Duration(milliseconds: 300);
    tester.addListener(() {
      if (tester.asking) tester.answer(heard(clip()) ? HeardAnswer.yes : HeardAnswer.no);
    });
    return (tester, receiver);
  }

  test('what plays, what is refused and what stays silent', () async {
    final (tester, receiver) = device(
      (clip) => clip == 'av1' || clip == 'uhd' ? CastVerdict.refuses : CastVerdict.plays,
      (clip) => clip != 'dts' && clip != 'trueHd',
    );
    expect(await tester.run(), isTrue);
    expect(tester.phase, FormatTestPhase.done);
    expect(tester.done, tester.total);
    expect(tester.results, {
      PlaybackFormat.hevc: true,
      PlaybackFormat.av1: false,
      PlaybackFormat.vp9: true,
      PlaybackFormat.uhd: false,
      PlaybackFormat.hdr: true,
      PlaybackFormat.dolby: true,
      PlaybackFormat.dts: false,
      PlaybackFormat.trueHd: false,
      PlaybackFormat.flac: true,
    });
    // Refused ones twice, and each time twice by the player, the plain one again ahead of the sounds, the rest
    // once, and the device is let go after.
    expect(receiver.loads, hasLength(tester.total + 7));
    expect(receiver.closedWithStop, isTrue);
  });

  test('sound with a black screen does not count as playing', () async {
    final (tester, _) = device((clip) => clip == 'hevc' ? CastVerdict.noPicture : CastVerdict.plays, (_) => false);
    tester.enough = const Duration(milliseconds: 3500);
    tester.addListener(() {
      if (tester.results.isNotEmpty) tester.cancel();
    });
    await tester.run();
    expect(tester.results, {PlaybackFormat.hevc: false});
  }, timeout: const Timeout(Duration(seconds: 40)));

  test('a television that plays nothing at all says nothing about formats', () async {
    final (tester, _) = device((_) => CastVerdict.refuses, (_) => true);
    expect(await tester.run(), isFalse);
    expect(tester.phase, FormatTestPhase.nothingPlayed);
    expect(tester.results, isEmpty);
  });

  test('a device still waking up gets a second go, and the pictures come before any question', () async {
    var loads = 0;
    late List<PlaybackFormat> known;
    final (tester, _) = device((_) => loads++ == 0 ? CastVerdict.refuses : CastVerdict.plays, (_) => true);
    var asked = false;
    tester.addListener(() {
      if (!tester.asking || asked) return;
      asked = true;
      known = tester.results.keys.toList();
    });
    expect(await tester.run(), isTrue);
    expect(tester.phase, FormatTestPhase.done);
    expect(known, PlaybackFormat.values.where((format) => !format.isSound));
  });

  test('with the volume down only the pictures are tested', () async {
    final (tester, _) = device((_) => CastVerdict.plays, (_) => false);
    expect(await tester.run(), isTrue);
    expect(tester.phase, FormatTestPhase.noSound);
    expect(tester.results.keys.where((format) => format.isSound), isEmpty);
    expect(tester.results, hasLength(5));
  });

  test("the app's own player: judged by its picture, no question, and silent", () async {
    final receiver = FakeCastReceiver(judge: (_) => CastVerdict.plays);
    var asked = false;
    late FormatTester tester;
    tester = FormatTester(
      asksSound: false,
      check: (player) async {
        expect(tester.player, same(player));
        return tester.current != PlaybackFormat.uhd;
      },
      open: (streams, onEnded) async => CastMediaPlayer(
        MessageCastMediaLink(receiver),
        'TV',
        deviceHost: '127.0.0.1',
        streamBuilder: streams,
        onSessionEnded: onEnded,
      ),
      assets: _Files(),
    )..enough = const Duration(milliseconds: 300);
    tester.addListener(() => asked |= tester.asking);
    expect(await tester.run(), isTrue);
    expect(asked, isFalse);
    expect(tester.results, {for (final format in PlaybackFormat.values) format: format != PlaybackFormat.uhd});
    expect(tester.player, isNull);
  });

  test('cancelled, nothing is kept', () async {
    final (tester, receiver) = device((_) => CastVerdict.plays, (_) => true);
    tester.addListener(() {
      if (tester.results.length == 2) tester.cancel();
    });
    expect(await tester.run(), isFalse);
    expect(tester.phase, FormatTestPhase.idle);
    expect(receiver.closedWithStop, isTrue);
  });

  test('a device that cannot be reached is no answer either', () async {
    final tester = FormatTester(open: (_, _) async => throw StateError('unreachable'));
    expect(await tester.run(), isFalse);
    expect(tester.phase, FormatTestPhase.nothingPlayed);
  });
}
