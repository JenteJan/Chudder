// "What each device plays": every size and look, and by remote - the choice
// for a format, the device, the test and its question.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/profiles/format_choices.dart';
import 'package:chudder/providers/cast_provider.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/screens/settings/device_formats_dialog.dart';
import 'package:chudder/screens/settings/settings_list_tile.dart';
import 'package:chudder/wrappers/players/cast/desktop/cast_mdns_discovery.dart';
import 'package:chudder/wrappers/players/format_tester.dart';
import 'package:chudder/wrappers/players/remote_device.dart';

import '../dpad/dpad_walk.dart' show focusNodeIn;
import 'harness/screen_app.dart';

final _livingRoom = RemoteDevice.desktopChromecast(
  const CastDeviceInfo(id: 'living', name: 'Living room', host: '192.0.2.7', port: 8009, model: 'Chromecast HD'),
);

class _Cast extends CastNotifier {
  _Cast(super.ref) {
    state = CastState(devices: [_livingRoom]);
  }

  @override
  Future<void> discover({Duration timeout = const Duration(seconds: 5)}) async {}
}

/// Halfway through, with the tone playing.
class _Asking extends FormatTester {
  _Asking() : super(open: (_, _) async => throw UnimplementedError());
  final List<HeardAnswer> answers = [];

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
    await r.tester.tap(find.text('Living room').last);
    await r.settle();
    expect(find.text('Sent as it is · tested here'), findsOneWidget);
    expect(find.text('Converted by the server · tested here'), findsOneWidget);
    await r.capture('device_formats_cast');
  });

  renderScreen('device_formats_remote', sizes: const [ScreenSize.deskKeys], (r) async {
    final asking = _Asking();
    final settings = await _open(r, more: [formatTesterProvider.overrideWith((ref, device) => asking)]);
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

    await pick('Device', 'Living room');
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
    await press(r, LogicalKeyboardKey.enter);
    expect(asking.answers, [HeardAnswer.yes]);
  });
}
