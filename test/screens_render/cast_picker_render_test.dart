// The cast window while a Chromecast plays through Jellyfin's receiver: one
// press has it play the original files, by touch or by remote.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/providers/cast_provider.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/screens/video_player/components/cast_button.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/wrappers/players/cast/desktop/cast_mdns_discovery.dart';
import 'package:chudder/wrappers/players/remote_device.dart';

import '../dpad/dpad_walk.dart' show focusNodeIn, walkDpad;
import 'harness/screen_app.dart';

RemoteDevice _chromecast(String id, String name) => RemoteDevice.desktopChromecast(
  CastDeviceInfo(id: id, name: name, host: '192.0.2.7', port: 8009, model: 'Chromecast HD'),
);

class _Cast extends CastNotifier {
  _Cast(super.ref) {
    state = CastState(
      devices: [_living, _chromecast('bedroom', 'Bedroom')],
      status: CastConnectionStatus.connected,
      connectedDeviceId: _living.id,
      connectedDeviceName: _living.name,
      canLeavePlaying: true,
      feed: feed,
    );
  }

  static final _living = _chromecast('living', 'Living room');
  static bool answers = true;
  static RemoteFeed? feed;
  final connects = <String>[];

  @override
  RemoteDevice? get couldPlayOriginals => _living;

  @override
  Future<void> discover({Duration timeout = const Duration(seconds: 5)}) async {}

  @override
  Future<void> connect(RemoteDevice device, {bool originals = false}) async {
    connects.add(device.id);
    if (!answers) state = CastState(devices: state.devices, error: 'It did not answer');
  }
}

void main() {
  final offer = find.widgetWithText(LookButton, 'Fewer transcodes? Play original files');

  Future<_Cast> openPicker(ScreenRender r) async {
    late _Cast cast;
    await r.open('/dashboard', overrides: [castProvider.overrideWith((ref) => cast = _Cast(ref))]);
    final context = r.tester.element(find.byType(Scaffold).last);
    late WidgetRef ref;
    showDialog<void>(
      context: context,
      builder: (_) => Consumer(
        builder: (_, r, _) {
          ref = r;
          return const SizedBox.shrink();
        },
      ),
    );
    await r.settle();
    final shell = ref.context;
    showCastPicker(shell, ref);
    await r.settle();
    return cast;
  }

  // Not on a television: it is what is cast to.
  const sizes = [ScreenSize.phone, ScreenSize.tablet, ScreenSize.desktop, ScreenSize.wide];
  renderScreen('cast_picker', sizes: sizes, (r) async {
    _Cast.answers = true;
    final cast = await openPicker(r);
    expect(offer, findsOneWidget);
    await r.capture('cast_picker_chromecast');
    await r.tester.tap(offer);
    await r.settle();
    expect(cast.connects, [_Cast._living.id]);
    expect(r.container.read(clientSettingsProvider).castOriginalFiles, isTrue);
    expect(offer, findsNothing, reason: 'the window closes');
  });

  renderScreen('cast_picker_feed', sizes: sizes, (r) async {
    addTearDown(() => _Cast.feed = null);
    _Cast.answers = true;
    _Cast.feed = RemoteFeed.throughApp;
    await openPicker(r);
    expect(find.textContaining('goes through this device'), findsOneWidget);
    await r.capture('cast_picker_through_app');
  });

  renderScreen('cast_picker_remote', sizes: const [ScreenSize.deskKeys], (r) async {
    _Cast.answers = false;
    final cast = await openPicker(r);
    (await walkDpad(r.tester)).expectAllReachable(within: find.byType(BottomSheet));
    focusNodeIn(offer).requestFocus();
    await r.tester.pump();
    await press(r, LogicalKeyboardKey.enter);
    await r.settle();
    expect(cast.connects, [_Cast._living.id]);
    // Not reached: the window stays for the error, and the choice is undone.
    expect(find.text('It did not answer'), findsOneWidget);
    expect(r.container.read(clientSettingsProvider).castOriginalFiles, isFalse);
  });
}
