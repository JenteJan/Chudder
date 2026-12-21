import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/wrappers/players/display_hdr.dart';

/// A video output that records what it is asked, like media_kit's on Windows.
class _FakeOutput implements HdrVideoOutput {
  final calls = <String>[];

  /// What the next `setHdr(true)` answers; true once these run out.
  final onAnswers = <bool>[];

  /// `setHdr(false)` fails, as on an output whose player is going away.
  bool offThrows = false;

  bool hdr = false;

  @override
  Future<bool> setHdr(bool enabled) async {
    calls.add('setHdr($enabled)');
    if (!enabled && offThrows) throw PlatformException(code: 'gone');
    final ok = enabled ? (onAnswers.isEmpty ? true : onAnswers.removeAt(0)) : true;
    if (ok) hdr = enabled;
    return ok;
  }

  @override
  Future<void> setHdrPaperWhite(double nits) async => calls.add('paperWhite($nits)');

  @override
  bool followsContent = false;
}

/// One film player's HDR (see [PlayerHdr]): the window and its own output go
/// to HDR for an HDR film on a display in HDR, the HDR switch shows whenever
/// that is on or could be, and no other player - one stopping, one going
/// away late - can take that away from it.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('chudder/hdr');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  var displayHdr = true;
  final window = <bool>[];
  final players = <PlayerHdr>[];

  PlayerHdr player(_FakeOutput? output) {
    final hdr = PlayerHdr(output: () => output == null ? null : Future.value(output));
    hdr.attach();
    players.add(hdr);
    return hdr;
  }

  Future<void> settle() async {
    for (var round = 0; round < 4; round++) {
      for (final hdr in players) {
        await hdr.settled;
      }
      await pumpEventQueue();
    }
  }

  Future<void> displayChanges(bool hdr) async {
    displayHdr = hdr;
    await messenger.handlePlatformMessage(
      'chudder/hdr',
      const StandardMethodCodec().encodeMethodCall(MethodCall('displayHdrChanged', hdr)),
      (_) {},
    );
    await settle();
  }

  /// The switch is there whenever the picture is in HDR.
  void expectConsistent() {
    if (DisplayHdr.active.value) {
      expect(DisplayHdr.available.value, isTrue, reason: 'HDR on, so the HDR switch shows');
    }
  }

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    displayHdr = true;
    // As heard last: no change to follow when the first film asks.
    DisplayHdr.display.value = true;
    window.clear();
    DisplayHdr.enabled.value = true;
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'supported':
          return true;
        case 'displayHdr':
          return displayHdr;
        case 'setHdr':
          window.add((call.arguments as Map)['enabled'] as bool);
          return true;
      }
      return null;
    });
  });

  tearDown(() async {
    for (final hdr in players) {
      hdr.stop();
    }
    await settle();
    for (final hdr in players) {
      hdr.detach();
    }
    players.clear();
    DisplayHdr.debugShow();
    DisplayHdr.enabled.value = true;
    DisplayHdr.display.value = false;
    messenger.setMockMethodCallHandler(channel, null);
    debugDefaultTargetPlatformOverride = null;
  });

  test('an HDR film on a display in HDR goes to HDR, with the switch to take it out', () async {
    final output = _FakeOutput();
    final film = player(output)..content = true;
    film.update();
    await settle();

    expect(window.last, isTrue);
    expect(output.hdr, isTrue);
    expect(DisplayHdr.active.value, isTrue);
    expect(DisplayHdr.available.value, isTrue);
  });

  test('the HDR switch takes the picture to SDR and back while it plays', () async {
    final output = _FakeOutput();
    final film = player(output)..content = true;
    film.update();
    await settle();

    DisplayHdr.enabled.value = false;
    await settle();
    expect(output.hdr, isFalse, reason: 'tone-mapped to SDR');
    expect(window.last, isFalse);
    expect(DisplayHdr.active.value, isFalse);
    expect(DisplayHdr.available.value, isTrue, reason: 'the switch stays, to turn HDR back on');

    DisplayHdr.enabled.value = true;
    await settle();
    expect(output.hdr, isTrue);
    expect(window.last, isTrue);
    expect(DisplayHdr.active.value, isTrue);
    expect(DisplayHdr.available.value, isTrue);
  });

  test('another player stopping leaves the film in HDR, with its switch', () async {
    final output = _FakeOutput();
    final film = player(output)..content = true;
    film.update();
    await settle();

    // The photo viewer's clip, or the music player, done with its SDR file.
    final other = player(_FakeOutput());
    other.stop();
    await settle();

    expect(DisplayHdr.active.value, isTrue);
    expect(DisplayHdr.available.value, isTrue, reason: 'the film is still in HDR');
    expect(window.last, isTrue);
    expectConsistent();
  });

  test('the player going away late does not take the next one out of HDR', () async {
    final first = _FakeOutput();
    final old = player(first)..content = true;
    old.update();
    await settle();

    // The next film, in a new player, is in HDR before the old one is gone.
    final second = _FakeOutput();
    final film = player(second)..content = true;
    film.update();
    await settle();
    old.stop();
    await settle();

    expect(second.hdr, isTrue);
    expect(window.last, isTrue, reason: 'the window stays HDR for the film playing');
    expect(DisplayHdr.active.value, isTrue);
    expect(DisplayHdr.available.value, isTrue);
  });

  test('an output that refused HDR is asked again on the next change', () async {
    final output = _FakeOutput()..onAnswers.add(false);
    final film = player(output)..content = true;
    film.update();
    await settle();
    expect(DisplayHdr.active.value, isFalse);
    expect(window.last, isFalse, reason: 'the window goes back to SDR with its output');

    // The next video params for the same film.
    film.update();
    await settle();
    expect(output.hdr, isTrue);
    expect(DisplayHdr.active.value, isTrue);
    expectConsistent();
  });

  test('a switch back to SDR that fails leaves no HDR state behind', () async {
    final output = _FakeOutput();
    final film = player(output)..content = true;
    film.update();
    await settle();

    output.offThrows = true;
    await displayChanges(false);

    expect(window.last, isFalse, reason: 'the window still leaves HDR');
    expect(DisplayHdr.active.value, isFalse);
    expect(DisplayHdr.available.value, isFalse);
    expectConsistent();
  });

  test('a new output starts over: the next film goes to HDR again', () async {
    final first = _FakeOutput();
    var output = first;
    final hdr = PlayerHdr(output: () => Future.value(output))..attach();
    players.add(hdr);
    hdr.content = true;
    hdr.update();
    await settle();

    // A new mpv context: the old output is gone with it, the window is not.
    hdr.stop();
    final second = _FakeOutput();
    output = second;
    hdr.outputReplaced();
    await settle();
    hdr.content = true;
    hdr.update();
    await settle();

    expect(first.calls, isNot(contains('setHdr(false)')), reason: 'gone with its context');
    expect(second.hdr, isTrue);
    expect(window.last, isTrue);
    expect(DisplayHdr.active.value, isTrue);
    expect(DisplayHdr.available.value, isTrue);
  });

  test('an SDR film, or none, leaves everything SDR without a switch', () async {
    final output = _FakeOutput();
    final film = player(output);
    film.update();
    await settle();
    expect(output.calls, isEmpty);
    expect(window, isEmpty);
    expect(DisplayHdr.available.value, isFalse);

    final noTexture = player(null)..content = true;
    noTexture.update();
    await settle();
    expect(DisplayHdr.available.value, isFalse);
    expect(DisplayHdr.active.value, isFalse);
  });

  test('HDR in the video layer of a television lights the badge, with no switch', () async {
    final screen = _Television({'hdr10', 'hlg'});
    DisplayHdr.debugUsePlatform(screen);
    addTearDown(() => DisplayHdr.debugUsePlatform(null));
    final tv = PlayerHdr(output: () => null, inLayer: () => true)..attach();
    players.add(tv);
    tv.content = true;
    await tv.followLayer('pq');
    expect(DisplayHdr.active.value, isTrue);
    expect(DisplayHdr.available.value, isFalse, reason: 'the television decides; nothing to switch');
    tv.stop();
    await settle();
    expect(DisplayHdr.active.value, isFalse);

    // A screen without HLG: an HLG film is not HDR on it.
    screen.formats.remove('hlg');
    tv.content = true;
    await tv.followLayer('hlg');
    expect(DisplayHdr.active.value, isFalse);
  });
}

/// A television's screen and the HDR formats it takes (as Android says).
class _Television extends HdrPlatform {
  _Television(this.formats);

  final Set<String> formats;

  @override
  Future<bool> takesFormat(String gamma) async =>
      gamma == 'hlg' ? formats.contains('hlg') : formats.any((format) => format != 'hlg');
}
