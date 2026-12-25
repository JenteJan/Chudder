// "What each device plays": every size and look, and by remote - the choice
// for a format, the device, the test and its question.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/settings/client_settings_model.dart';
import 'package:chudder/profiles/format_choices.dart';
import 'package:chudder/providers/cast_provider.dart';
import 'package:chudder/providers/device_formats_provider.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/screens/settings/device_formats_dialog.dart';
import 'package:chudder/screens/settings/settings_list_tile.dart';
import 'package:chudder/wrappers/players/cast/airplay_receiver.dart';
import 'package:chudder/wrappers/players/cast/desktop/cast_mdns_discovery.dart';
import 'package:chudder/wrappers/players/format_tester.dart';
import 'package:chudder/wrappers/players/remote_device.dart';

import '../dpad/dpad_walk.dart' show focusNodeIn;
import 'harness/screen_app.dart';

/// As a scan lists it: a new entry each time.
RemoteDevice _found() => RemoteDevice.desktopChromecast(
  const CastDeviceInfo(id: 'living', name: 'Living room', host: '192.0.2.7', port: 8009, model: 'Chromecast HD'),
);

final _livingRoom = _found();

class _Cast extends CastNotifier {
  _Cast(super.ref) {
    state = CastState(devices: [_livingRoom]);
  }

  void listed(List<RemoteDevice> devices) => state = CastState(devices: devices);

  @override
  Future<void> discover({Duration timeout = const Duration(seconds: 5)}) async {}
}

/// Halfway through, with the tone playing.
class _Asking extends FormatTester {
  _Asking() : super(open: (_, _) async => throw UnimplementedError());
  final List<HeardAnswer> answers = [];
  bool dropped = false;

  void finish(Map<PlaybackFormat, bool> found) {
    results.addAll(found);
    asking = false;
    phase = FormatTestPhase.done;
    notifyListeners();
  }

  @override
  void dispose() {
    dropped = true;
    super.dispose();
  }

  @override
  Future<bool> run() async {
    phase = FormatTestPhase.running;
    current = PlaybackFormat.dolby;
    asking = true;
    done = 6;
    notifyListeners();
    return false;
  }

  @override
  void answer(HeardAnswer heard) => answers.add(heard);
}

/// This device's own player, busy with a clip until it is told otherwise.
class _Own extends FormatTester {
  _Own() : super(open: (_, _) async => throw UnimplementedError());
  Completer<bool> _run = Completer();

  @override
  Future<bool> run() {
    _run = Completer();
    phase = FormatTestPhase.running;
    current = PlaybackFormat.hevc;
    notifyListeners();
    return _run.future;
  }

  void finish(Map<PlaybackFormat, bool> found) {
    results.addAll(found);
    phase = FormatTestPhase.done;
    notifyListeners();
    _run.complete(true);
  }

  @override
  void cancel() {
    if (_run.isCompleted) return;
    phase = FormatTestPhase.idle;
    notifyListeners();
    _run.complete(false);
  }
}

Future<ClientSettingsNotifier> _open(ScreenRender r, {List<Override> more = const []}) async {
  await r.open('/settings', overrides: [castProvider.overrideWith(_Cast.new), ...more]);
  final settings = r.container.read(clientSettingsProvider.notifier);
  settings.update(
    (current) => current.copyWith(
      castOriginalFiles: true,
      castFormatTests: {
        _livingRoom.id: {'hevc': 'original', 'av1': 'convert'},
      },
      castFormats: {
        _livingRoom.id: {'dolby': 'original'},
      },
    ),
  );
  showDeviceFormats(r.tester.element(find.byType(Scaffold).last));
  await r.settle();
  return settings;
}

void main() {
  renderScreen('device_formats', (r) async {
    await _open(r);
    await r.capture('device_formats_here');
    if (r.size == ScreenSize.tv || find.text('Device').evaluate().isEmpty) return;
    await r.tester.tap(find.text('Device'));
    await r.settle();
    await r.tester.tap(find.text('Living room (Chromecast HD)').last);
    await r.settle();
    expect(find.text('Plays here, sent as it is'), findsOneWidget);
    expect(find.text('Does not play here, converted'), findsOneWidget);
    expect(find.text('Tested'), findsNWidgets(2));
    await r.capture('device_formats_cast');
  });

  // Nothing to test there: the television is picked from the system's list.
  renderScreen('device_formats_airplay', sizes: const [ScreenSize.deskKeys], (r) async {
    const lg = AirPlayReceiver(manufacturer: 'LG Electronics', model: '43UP77006LB');
    final device = RemoteDevice.airplay(airplay: const [lg]);
    await _open(r);
    Navigator.of(r.tester.element(find.byType(DeviceFormatsView))).pop();
    await r.settle();
    showDeviceFormats(r.tester.element(find.byType(Scaffold).last), device: PlaybackDevice.cast(device));
    await r.settle();
    expect(find.text('AirPlay'), findsWidgets);
    final answers = r.container.read(formatAnswersProvider(PlaybackDevice.cast(device)));
    expect(
      [for (final MapEntry(:key, :value) in answers.entries) if (value.original) key],
      [PlaybackFormat.hevc, PlaybackFormat.uhd, PlaybackFormat.hdr],
    );
    await r.capture('device_formats_airplay');
  });

  renderScreen('device_formats_remote', sizes: const [ScreenSize.deskKeys], (r) async {
    late _Asking asking;
    final settings = await _open(
      r,
      more: [
        formatTesterProvider.overrideWith((ref, device) {
          asking = _Asking();
          ref.onDispose(asking.dispose);
          return asking;
        }),
      ],
    );
    Future<void> pick(String row, String choice) async {
      focusNodeIn(find.ancestor(of: find.text(row), matching: find.byType(SettingsListTile)).first).requestFocus();
      await r.tester.pump();
      await press(r, LogicalKeyboardKey.enter);
      await r.settle();
      Focus.of(r.tester.element(find.text(choice).last)).requestFocus();
      await r.tester.pump();
      await press(r, LogicalKeyboardKey.enter);
      await r.settle();
    }

    await pick('Device', 'Living room (Chromecast HD)');
    // Below the fold: down to it by remote, which brings it on screen.
    for (var i = 0; i < 40 && find.text('Image subtitles (PGS, VobSub)').evaluate().isEmpty; i++) {
      await press(r, LogicalKeyboardKey.arrowDown);
      await r.settle();
    }
    await pick('Image subtitles (PGS, VobSub)', 'Always show');
    expect(settings.state.castSubtitles, CastSubtitleChoice.alwaysShow);
    await r.capture('device_formats_subtitles');
    focusNodeIn(find.widgetWithText(SettingsListTile, 'Keep the look of ASS subtitles')).requestFocus();
    await r.tester.pump();
    await press(r, LogicalKeyboardKey.enter);
    expect(settings.state.castStyledSubtitles, isTrue);
    // The switch over it: off, there is nothing to choose; on again by remote.
    settings.setCastOriginalFiles(false);
    await r.settle();
    expect(find.text('AV1'), findsNothing);
    await r.capture('device_formats_off');
    focusNodeIn(find.widgetWithText(SettingsListTile, 'Cast with Google\'s player')).requestFocus();
    await r.tester.pump();
    await press(r, LogicalKeyboardKey.enter);
    await r.settle();
    expect(settings.state.castOriginalFiles, isTrue);
    await pick('AV1', 'Original');
    expect(settings.state.castFormats.of(_livingRoom.id), {
      PlaybackFormat.dolby: FormatChoice.original,
      PlaybackFormat.av1: FormatChoice.original,
    });
    expect(find.text('Sent as it is · your choice'), findsWidgets);

    // The test: the button, then the question with the answer under the thumb.
    Focus.of(r.tester.element(find.text('Test this device'))).requestFocus();
    await r.tester.pump();
    await press(r, LogicalKeyboardKey.enter);
    await r.settle();
    expect(find.text('Do you hear a tone?'), findsOneWidget);
    await r.capture('device_formats_question');
    // A scan ends meanwhile: the same device listed anew, then missed.
    final cast = r.container.read(castProvider.notifier) as _Cast;
    for (final devices in [
      [_found()],
      <RemoteDevice>[],
    ]) {
      cast.listed(devices);
      await r.settle();
      expect(asking.dropped, isFalse);
      expect(find.text('Do you hear a tone?'), findsOneWidget);
    }
    await press(r, LogicalKeyboardKey.enter);
    expect(asking.answers, [HeardAnswer.yes]);

    // Done: what came of it is said by name.
    asking.finish({PlaybackFormat.hevc: true, PlaybackFormat.hdr: true, PlaybackFormat.uhd: false});
    await r.settle();
    expect(find.textContaining('Plays here: HEVC, HDR'), findsOneWidget);
    expect(find.textContaining('Converted from now on: 4K'), findsOneWidget);
    expect(find.textContaining('Automatic now follows these test results'), findsOneWidget);
    await r.capture('device_formats_done');
  });

  renderScreen('device_formats_own', sizes: const [ScreenSize.phone, ScreenSize.deskKeys, ScreenSize.wide], (r) async {
    late _Own own;
    final settings = await _open(
      r,
      more: [
        formatTesterProvider.overrideWith((ref, device) {
          own = _Own();
          ref.onDispose(own.dispose);
          return own;
        }),
      ],
    );
    Future<void> start() async {
      Focus.of(r.tester.element(find.text('Test this device'))).requestFocus();
      await r.tester.pump();
      await press(r, LogicalKeyboardKey.enter);
      await r.settle();
      expect(find.text('Playing HEVC'), findsOneWidget);
    }

    await start();
    await r.capture('device_formats_own_running');
    // Stop has the focus: one press ends it, back at the page, nothing kept.
    await press(r, LogicalKeyboardKey.enter);
    await r.settle();
    expect(find.text('Playing HEVC'), findsNothing);
    expect(find.text('What each device plays'), findsWidgets);
    expect(settings.state.playerFormatTests, isEmpty);
    expect(Focus.of(r.tester.element(find.text('Test this device'))).hasFocus, isTrue);

    await start();
    own.finish({PlaybackFormat.hevc: true, PlaybackFormat.uhd: false});
    await r.settle();
    expect(find.textContaining('Converted from now on: 4K'), findsOneWidget);
    expect(settings.state.playerFormatTests, isNotEmpty);
    expect(Focus.of(r.tester.element(find.text('Test this device'))).hasFocus, isTrue);
    await r.capture('device_formats_own_done');
  });
}
