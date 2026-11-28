// The one panel (LookPanel) under every button look: the SyncPlay sheet is
// the same panel in the player and out of it, a bottom sheet is attached to
// the bottom edge of the screen, glass frosts whole panels (and never the
// settings groups), and the dialogs sit on the same panel.

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/look_capture.dart';

import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/models/syncplay/syncplay_models.dart';
import 'package:chudder/screens/settings/widgets/settings_list_group.dart';
import 'package:chudder/screens/shared/default_alert_dialog.dart';
import 'package:chudder/theme.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/widgets/shared/look_panel.dart';
import 'package:chudder/widgets/shared/modal_bottom_sheet.dart';
import 'package:chudder/widgets/syncplay/syncplay_group_sheet.dart';
import 'package:chudder/widgets/syncplay/syncplay_utils.dart';

import 'dpad/dpad_walk.dart';
import 'widgets/syncplay/syncplay_fakes.dart';

Future<BuildContext> _pump(
  WidgetTester tester,
  ButtonLook look, {
  List<Override> overrides = const [],
  Size size = const Size(800, 600),
  Widget? body,
  EdgeInsets viewPadding = EdgeInsets.zero,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.view.padding = FakeViewPadding(bottom: viewPadding.bottom, top: viewPadding.top);
  tester.view.viewPadding = FakeViewPadding(bottom: viewPadding.bottom, top: viewPadding.top);
  addTearDown(tester.view.reset);
  final theme = FladderTheme.theme(
    FladderTheme.defaultScheme(Brightness.dark),
    DynamicSchemeVariant.tonalSpot,
    look: look,
  );
  late BuildContext page;
  await loadLookCaptureFonts(tester);
  await tester.pumpWidget(
    ProviderScope(
      overrides: overrides,
      child: AdaptiveLayout(
        data: dpadLayout(size),
        child: MaterialApp(
          theme: theme,
          darkTheme: theme,
          themeMode: ThemeMode.dark,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) {
                page = context;
                return body ?? const SizedBox.expand();
              },
            ),
          ),
        ),
      ),
    ),
  );
  await lookCaptureAfter(tester, 'panels');
  await _settle(tester);
  return page;
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 120));
  }
}

/// Lets the "created"/"joined" note time out, so no timer is left behind.
Future<void> _letNotesGo(WidgetTester tester) async {
  for (var i = 0; i < 7; i++) {
    await tester.pump(const Duration(seconds: 1));
  }
}

Widget _rows(int count) => Column(
  mainAxisSize: MainAxisSize.min,
  children: [for (var i = 0; i < count; i++) SizedBox(height: 48, child: Text('Row $i'))],
);

void main() {
  for (final look in ButtonLook.values) {
    group(look.name, () {
      for (final playerOpen in [true, false]) {
        testWidgets('the SyncPlay sheet is a LookPanel ${playerOpen ? 'in' : 'out of'} the player', (tester) async {
          final syncPlay = FixedSyncPlay(inGroup(groupState: SyncPlayGroupState.paused));
          final page = await _pump(
            tester,
            look,
            size: const Size(1280, 720),
            overrides: await syncPlayOverrides(syncPlay: syncPlay, playerOpen: playerOpen),
          );
          showSyncPlaySheet(page);
          await _settle(tester);
          expect(tester.takeException(), isNull);
          final panel = find.ancestor(of: find.byType(SyncPlayGroupSheet), matching: find.byType(LookPanel));
          expect(panel, findsOneWidget);
          expect(
            find.ancestor(of: find.byType(SyncPlayGroupSheet), matching: find.byType(BackdropFilter)),
            look == ButtonLook.glass && !playerOpen ? findsOneWidget : findsNothing,
            reason: 'glass frosts the panel once, but never over the playing picture (a live blur there '
                'is redone every video frame); the other looks do not',
          );
          Navigator.of(tester.element(find.byType(SyncPlayGroupSheet))).pop();
          await _letNotesGo(tester);
        });
      }

      for (final (name, size, rows) in [
        ('short, on a phone', const Size(400, 800), 3),
        ('long, on a phone', const Size(400, 800), 40),
        ('on a wide window', const Size(1600, 900), 5),
      ]) {
        testWidgets('a bottom sheet reaches the bottom of the screen ($name)', (tester) async {
          final page = await _pump(tester, look, size: size, viewPadding: const EdgeInsets.only(bottom: 24));
          showBottomSheetPill(context: page, content: (context, _) => _rows(rows));
          await _settle(tester);
          expect(tester.takeException(), isNull);
          final panel = find.byType(LookPanel);
          expect(panel, findsOneWidget);
          final rect = tester.getRect(panel);
          expect(rect.bottom, size.height, reason: 'attached to the bottom edge');
          expect(rect.height, lessThanOrEqualTo(size.height * LookSheet.maxHeightFactor + 0.01));
          if (size.width > LookSheet.maxWidth) {
            expect(rect.width, LookSheet.maxWidth);
            expect(rect.center.dx, size.width / 2, reason: 'centred on a wide window');
          } else {
            expect(rect.width, size.width, reason: 'full width');
          }
          // The safe area is padding inside the panel, under the last row.
          final last = find.text('Row ${rows - 1}');
          if (rows < 10) expect(tester.getRect(last).bottom, lessThanOrEqualTo(size.height - 24));
          // No outline or fill of the route's own round it.
          final sheet = tester.widget<BottomSheet>(find.byType(BottomSheet));
          expect(sheet.backgroundColor, Colors.transparent);
          expect(sheet.shape, const RoundedRectangleBorder());
        });
      }

      testWidgets('a confirm dialog is a centred LookPanel', (tester) async {
        final page = await _pump(tester, look);
        showDefaultAlertDialog(
          page,
          'Delete it?',
          'It cannot be undone.',
          (context) => Navigator.of(context).pop(),
          'Delete',
          (context) => Navigator.of(context).pop(),
          'Cancel',
        );
        await _settle(tester);
        expect(tester.takeException(), isNull);
        final rect = tester.getRect(find.byType(LookPanel));
        expect(rect.center.dx, closeTo(400, 1));
        expect(rect.center.dy, closeTo(300, 1));
      });

      testWidgets('settings groups take the look surface and never blur', (tester) async {
        await _pump(
          tester,
          look,
          body: Builder(
            builder: (context) => ListView(
              children: settingsListGroup(context, const Text('Group'), [const Text('One'), const Text('Two')]),
            ),
          ),
        );
        expect(tester.takeException(), isNull);
        expect(find.byType(BackdropFilter), findsNothing);
        final box = tester.widget<Container>(
          find.ancestor(of: find.text('One'), matching: find.byType(Container)).first,
        );
        final decoration = box.decoration! as BoxDecoration;
        final scheme = Theme.of(tester.element(find.text('One'))).colorScheme;
        if (look == ButtonLook.glass) {
          expect(decoration.color, LookPanel.fillFor(look, scheme));
          expect(decoration.border, isNotNull);
        } else {
          expect(decoration.border, isNull);
        }
      });
    });
  }
}
