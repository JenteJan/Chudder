// The player's controls under a side panel are not drawn while it is open:
// its see-through pane showed them faintly, a second SyncPlay button under the
// panel's own header buttons on the television.

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/screens/video_player/components/player_side_panel.dart';

void main() {
  Future<void> pump(WidgetTester tester, {TextDirection direction = TextDirection.ltr}) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      Directionality(
        textDirection: direction,
        child: const MediaQuery(
          data: MediaQueryData(size: Size(1920, 1080)),
          child: UncoveredByPlayerPanel(
            child: Stack(
              children: [
                Positioned(left: 20, top: 20, child: SizedBox.square(dimension: 40, key: Key('start'))),
                Positioned(right: 20, top: 20, child: SizedBox.square(dimension: 40, key: Key('end'))),
              ],
            ),
          ),
        ),
      ),
    );
  }

  bool drawnAt(WidgetTester tester, Key key) {
    final clip = tester.renderObjectList<RenderClipRect>(find.byType(ClipRect)).firstOrNull;
    if (clip == null) return true;
    final center = tester.getCenter(find.byKey(key));
    return clip.clipper!.getClip(clip.size).contains(center);
  }

  tearDown(() => playerPanelsOpen.value = 0);

  testWidgets('nothing is cut while no panel is open', (tester) async {
    await pump(tester);
    expect(find.byType(ClipRect), findsNothing);
  });

  testWidgets('the end of the controls goes while a panel covers it, and comes back', (tester) async {
    await pump(tester);
    playerPanelsOpen.value = 1;
    await tester.pump();
    expect(drawnAt(tester, const Key('end')), isFalse);
    expect(drawnAt(tester, const Key('start')), isTrue);

    playerPanelsOpen.value = 0;
    await tester.pump();
    expect(find.byType(ClipRect), findsNothing);
  });

  testWidgets('right to left the panel and the cut are on the left', (tester) async {
    await pump(tester, direction: TextDirection.rtl);
    playerPanelsOpen.value = 1;
    await tester.pump();
    expect(drawnAt(tester, const Key('start')), isFalse);
    expect(drawnAt(tester, const Key('end')), isTrue);
  });
}
