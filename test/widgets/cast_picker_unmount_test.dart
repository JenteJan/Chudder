// The cast button can be gone by the time its picker closes: the floating
// window gives way to the bar on connect, the top bar drops its button while
// casting. The picker must still say the cast started.

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/providers/cast_provider.dart';
import 'package:chudder/screens/video_player/components/cast_button.dart';

import '../dpad/dpad_walk.dart';

class _Cast extends CastNotifier {
  _Cast(super.ref);

  @override
  Future<void> discover({Duration timeout = const Duration(seconds: 5)}) async {}

  void connectNow() => state = const CastState(status: CastConnectionStatus.connected, connectedDeviceName: 'TV');
}

void main() {
  testWidgets('connecting with the button removed underneath still calls onConnected', (tester) async {
    late _Cast cast;
    var connected = 0;
    await pumpDpad(
      tester,
      overrides: [castProvider.overrideWith((ref) => cast = _Cast(ref))],
      child: Consumer(builder: (context, ref, _) {
        // The host that drops the button once casting.
        if (ref.watch(castProvider.select((value) => value.isConnected))) return const SizedBox.expand();
        return Center(child: CastButton(onConnected: () => connected++));
      }),
    );

    await tester.tap(find.byType(CastButton));
    await tester.pumpAndSettle();
    expect(find.byType(CastButton), findsOneWidget);

    cast.connectNow();
    await tester.pump();
    expect(find.byType(CastButton), findsNothing, reason: 'the host took the button away');

    Navigator.of(tester.element(find.byType(Scaffold).first)).pop();
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(connected, 1);
  });
}
