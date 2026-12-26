// An HDR picture on a phone goes dark under Android's own volume panel: the
// player has the volume keys while one is up, and says the volume itself.
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/screens/video_player/components/video_player_volume_indicator.dart';
import 'package:chudder/wrappers/players/display_hdr.dart';

const _channel = MethodChannel('uk.jentejan.chudder/volume_keys');

void main() {
  testWidgets('the keys are taken with the HDR picture and given back with it', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final said = <Object?>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (call) async {
      said.add(call.arguments);
      return null;
    });
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final hdr = DisplayHdr.active as ValueNotifier<bool>;

    await tester.pumpWidget(
      ProviderScope(
        overrides: [sharedPreferencesProvider.overrideWithValue(preferences)],
        child: const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Scaffold(body: VideoPlayerVolumeIndicator()),
        ),
      ),
    );
    expect(said, isEmpty, reason: 'an ordinary film leaves the keys to Android');

    hdr.value = true;
    await tester.pump();
    expect(said, [true]);

    double opacity() => tester.widget<AnimatedOpacity>(find.byType(AnimatedOpacity)).opacity;
    expect(opacity(), 0);
    for (final volume in [100.0, 100.0]) {
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        _channel.name,
        _channel.codec.encodeMethodCall(MethodCall('volume', volume)),
        (_) {},
      );
      await tester.pump();
      expect(opacity(), 1, reason: 'as loud as it goes shows too');
      expect(find.textContaining('100'), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      expect(opacity(), 0);
    }

    hdr.value = false;
    await tester.pump();
    expect(said, [true, false]);

    hdr.value = true;
    await tester.pumpWidget(const SizedBox());
    expect(said, [true, false, true, false], reason: 'the player closed on an HDR film');
    hdr.value = false;
    debugDefaultTargetPlatformOverride = null;
  });
}
