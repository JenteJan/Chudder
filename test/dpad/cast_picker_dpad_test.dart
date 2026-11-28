// The cast picker by remote: a connect that hangs can be cancelled.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/providers/cast_provider.dart';
import 'package:chudder/screens/video_player/components/cast_button.dart';
import 'package:chudder/widgets/shared/look_button.dart';

import 'dpad_walk.dart';

/// Stuck connecting to a television that doesn't answer.
class _ConnectingCast extends CastNotifier {
  _ConnectingCast(super.ref) {
    state = const CastState(status: CastConnectionStatus.connecting, connectedDeviceName: 'TV Living Room');
  }

  int cancels = 0;

  @override
  Future<void> discover({Duration timeout = const Duration(seconds: 5)}) async {}

  @override
  void cancelConnect() {
    cancels++;
    state = state.copyWith(status: CastConnectionStatus.idle, error: null);
  }
}

void main() {
  testWidgets('connecting: the remote lands on Cancel and select stops the wait', (tester) async {
    late _ConnectingCast cast;
    await openDpad(
      tester,
      (context) => showCastPicker(context, context as WidgetRef),
      overrides: [
        castProvider.overrideWith((ref) => cast = _ConnectingCast(ref)),
      ],
    );
    expect(find.text('Connecting to TV Living Room…'), findsOneWidget);

    final walk = await walkDpad(tester);
    final cancelButton = find.widgetWithText(LookButton, 'Cancel');
    walk.expectStartsInside(cancelButton);
    walk.expectAllReachable(within: find.byType(BottomSheet));

    // The walk wandered off; back on Cancel, as on opening.
    focusNodeIn(cancelButton).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump(const Duration(milliseconds: 300));
    expect(cast.cancels, 1);
    expect(find.text('Cancel'), findsNothing);
    expect(find.textContaining('Connecting'), findsNothing);
  });
}
