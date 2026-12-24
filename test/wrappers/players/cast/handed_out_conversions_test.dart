// What the server made for a television is thrown away once that is done with
// it, and not a moment before.
import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/profiles/cast_stream_plan.dart';
import 'package:chudder/wrappers/players/cast/handed_out_conversions.dart';
import 'package:chudder/wrappers/players/cast/remote_stream.dart';
import 'package:chudder/wrappers/players/jellyfin_cast_channel.dart';

String _url(String session) => 'http://server/Videos/1/stream.mkv?DeviceId=me&PlaySessionId=$session';

RemoteStream _stream(String session, {CastStreamStep step = CastStreamStep.keepVideo}) =>
    RemoteStream(_url(session), transcoding: true, format: 'mkv/hevc', step: step);

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late List<String> asked;
  late bool away;
  late SpentConversions spent;
  late HandedOutConversions out;

  setUp(() {
    asked = [];
    away = false;
    spent = SpentConversions((conversion) async {
      expect(conversion.deviceId, 'me');
      asked.add(conversion.session);
      return !away;
    });
    out = HandedOutConversions(spent, device: 'tv');
  });

  Future<void> settle() => Future<void>.delayed(Duration.zero);

  test('without a session or a device there is nothing to ask', () {
    expect(conversionAt('http://server/Videos/1/stream?Static=true&DeviceId=me'), isNull);
    expect(conversionAt('http://server/Videos/1/stream.mkv?DeviceId=me&PlaySessionId='), isNull);
    expect(conversionAt('http://server/Videos/1/stream.mkv?PlaySessionId=a'), isNull);
    expect(conversionAt('http://server/a.mkv?deviceid=me&playsessionid=a'), (deviceId: 'me', session: 'a'));
  });

  test('the one before goes when the next one plays, not when it is asked for', () async {
    out
      ..made(_url('a'))
      ..plays(_url('a'))
      ..made(_url('b'))
      ..made(_url('c'));
    await settle();
    expect(asked, isEmpty);
    out
      ..plays(_url('c'))
      ..plays(_url('c'));
    await settle();
    expect(asked, ['a', 'b']);
    await out.over();
    expect(asked, ['a', 'b', 'c']);
    await out.over(close: true);
    expect(asked, ['a', 'b', 'c']);
  });

  test('back to the file itself, and the same address once more', () async {
    out
      ..made(_url('a'))
      ..plays(_url('a'))
      ..made(_url('a'))
      ..plays(_url('a'));
    await settle();
    expect(asked, isEmpty);
    out
      ..made('http://server/Videos/1/stream?Static=true')
      ..plays('http://server/Videos/1/stream?Static=true');
    await settle();
    expect(asked, ['a']);
  });

  test('played again after it was stopped, it is thrown away again', () async {
    out
      ..made(_url('a'))
      ..plays(_url('a'));
    await out.over();
    out.plays(_url('a'));
    await out.over(close: true);
    expect(asked, ['a', 'a']);
  });

  test('stopped before it played, it is thrown away again: the television may only then have asked for it', () async {
    out.made(_url('a'));
    await out.over();
    expect(asked, ['a']);
    out
      ..made(_url('b'))
      ..plays(_url('b'));
    await settle();
    expect(asked, ['a', 'a']);
    await out.over(close: true);
    expect(asked, ['a', 'a', 'b']);
  });

  test('also when nothing follows', () {
    fakeAsync((async) {
      out.made(_url('a'));
      unawaited(out.over(close: true));
      async.elapse(const Duration(seconds: 30));
      expect(asked, ['a', 'a']);
    });
  });

  test('a server that is away is asked once more, with what comes next', () async {
    away = true;
    out
      ..made(_url('a'))
      ..plays(_url('a'))
      ..made(_url('b'))
      ..plays(_url('b'));
    await settle();
    expect(asked, ['a']);
    out
      ..made(_url('c'))
      ..plays(_url('c'));
    await settle();
    expect(asked, ['a', 'a', 'b']);
    away = false;
    await out.over(close: true);
    expect(asked.skip(3), ['b', 'c']);
    await spent.giveUp(const []);
    expect(asked, hasLength(5));
  });

  test('a television out of reach keeps what it may play, until something else plays there', () async {
    out
      ..made(_url('a'))
      ..plays(_url('a'));
    await out.over(mayPlayOn: true, close: true);
    HandedOutConversions(spent, device: 'elsewhere')
      ..made(_url('x'))
      ..plays(_url('x'));
    final later = HandedOutConversions(spent, device: 'tv')..made(_url('b'));
    await settle();
    expect(asked, isEmpty);
    later.plays(_url('b'));
    await settle();
    expect(asked, ['a']);
  });

  test('a server that does not answer holds nothing up', () async {
    final silent = HandedOutConversions(SpentConversions((_) => Completer<bool>().future), device: 'tv')
      ..made(_url('a'));
    await silent.over(close: true).timeout(const Duration(seconds: 4));
  });

  test('a stream that was overtaken, and one of a step known not to play', () async {
    final slow = Completer<RemoteStream?>();
    final ladder = RemoteStreamLadder(learned: {'mkv/hevc': CastStreamStep.safe}, conversions: out);
    final first = ladder.open((_) => slow.future);
    await ladder.open((step) async => _stream(step == CastStreamStep.safe ? 'new' : 'unplayable', step: step));
    slow.complete(_stream('overtaken'));
    await first;
    await settle();
    expect(asked, ['unplayable', 'overtaken']);
    ladder.played();
    await settle();
    expect(asked, ['unplayable', 'overtaken']);
  });

  test('only a session the television itself ended is certainly over', () async {
    final heard = <CastSessionEvent>[];
    final channel = JellyfinCastChannel.instance;
    const name = 'uk.jentejan.chudder/cast';
    binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel(name), (_) async => null);
    await channel.startSessionMonitoring();
    final sub = channel.sessionEvents.listen(heard.add);
    Future<void> says(Map<String, Object?> event) => binding.defaultBinaryMessenger.handlePlatformMessage(
      name,
      const StandardMethodCodec().encodeMethodCall(MethodCall('onSessionEvent', event)),
      (_) {},
    );
    for (final reason in [2, 3, 6, 7, null]) {
      await says({'event': 'ended', 'detail': 0, 'reason': reason});
    }
    await settle();
    expect(heard, [
      CastSessionEvent.ended,
      CastSessionEvent.ended,
      CastSessionEvent.lost,
      CastSessionEvent.lost,
      CastSessionEvent.lost,
    ]);
    await sub.cancel();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel(name), null);
  });
}
