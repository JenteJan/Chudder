// The app's one confirm dialog and its one row of pick-one chips, in each of
// the three button looks, by remote: the dialog is a panel of the look, its
// cancel and confirm are both in reach, select presses them, and a chip row
// is walked end to end and picks by select.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/models/playback/playback_options_dialogue.dart';
import 'package:chudder/models/video_stream_model.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/screens/collections/open_containing_collection.dart';
import 'package:chudder/screens/shared/default_alert_dialog.dart';
import 'package:chudder/screens/shared/media/components/chip_button.dart';
import 'package:chudder/screens/shared/passcode_input.dart';
import 'package:chudder/theme.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/position_provider.dart';
import 'package:chudder/widgets/shared/button_group.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/look_choice_chips.dart';
import 'package:chudder/widgets/shared/look_panel.dart';
import 'package:chudder/widgets/shared/look_tile.dart';

import 'package:chudder/widgets/shared/look_spinner.dart';
import '../helpers/look_capture.dart';
import 'dpad_walk.dart';

Future<BuildContext> _pump(WidgetTester tester, ButtonLook look, {Widget? child}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  tester.view.physicalSize = const Size(1280, 720);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final theme = FladderTheme.theme(
    FladderTheme.defaultScheme(Brightness.dark),
    DynamicSchemeVariant.tonalSpot,
    look: look,
  );
  await loadLookCaptureFonts(tester);
  late BuildContext page;
  await tester.pumpWidget(
    ProviderScope(
      overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      child: AdaptiveLayout(
        data: dpadLayout(const Size(1280, 720)),
        child: MaterialApp(
          theme: theme,
          darkTheme: theme,
          themeMode: ThemeMode.dark,
          debugShowCheckedModeBanner: false,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Builder(
              builder: (context) {
                page = context;
                return child ?? const SizedBox.expand();
              },
            ),
          ),
        ),
      ),
    ),
  );
  await _settle(tester);
  return page;
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 120));
  }
}

Finder _action(LookRole role) => find.byWidgetPredicate((w) => w is LookButton && w.role == role);

void main() {
  for (final look in ButtonLook.values) {
    group(look.name, () {
      testWidgets('confirm: a panel of the look, cancel and confirm in reach, select confirms', (tester) async {
        final page = await _pump(tester, look);
        bool? answer;
        unawaited(
          showLookConfirm(
            page,
            title: 'Delete this download?',
            message: 'The file is removed from this device. It stays on the server.',
            confirmLabel: 'Delete',
            danger: true,
          ).then((value) => answer = value),
        );
        await _settle(tester);
        await lookCaptureAfter(tester, 'confirm');
        expect(tester.takeException(), isNull);
        expect(find.byType(LookAlertDialog), findsOneWidget);
        expect(find.descendant(of: find.byType(LookAlertDialog), matching: find.byType(LookPanel)), findsOneWidget);
        final cancel = _action(LookRole.plain);
        final confirm = _action(LookRole.danger);
        expect(cancel, findsOneWidget);
        expect(confirm, findsOneWidget);
        // Both the dialog's buttons are the same size.
        expect(tester.getSize(cancel).height, tester.getSize(confirm).height);
        expect(tester.getSize(confirm).height, LookDialogAction.height);

        // A remote starts on cancel, the harmless one, and reaches both.
        final walk = await walkDpad(tester);
        walk.expectStartsInside(cancel);
        walk.expectAllReachable(within: find.byType(LookAlertDialog));
        await expectPress(tester, from: cancel, key: LogicalKeyboardKey.arrowRight, to: confirm);

        // Lands on confirm; select confirms.
        focusNodeIn(confirm).requestFocus();
        await _settle(tester);
        await lookCaptureAfter(tester, 'confirm');
        await tester.sendKeyEvent(LogicalKeyboardKey.select);
        await _settle(tester);
        expect(answer, isTrue);
        expect(find.byType(LookAlertDialog), findsNothing);
      });

      testWidgets('confirm: cancel by select answers no; a plain question gets the main button', (tester) async {
        final page = await _pump(tester, look);
        bool? answer;
        unawaited(
          showLookConfirm(page, title: 'Scan the library?', confirmLabel: 'Scan').then((value) => answer = value),
        );
        await _settle(tester);
        expect(_action(LookRole.primary), findsOneWidget);
        expect(_action(LookRole.danger), findsNothing);
        await lookCaptureAfter(tester, 'confirm');
        // Enter on the cancel button the dialog opened on.
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await _settle(tester);
        expect(answer, isFalse);
      });

      testWidgets('confirm: a slow confirm shows a spinner and closes when done', (tester) async {
        final page = await _pump(tester, look);
        final work = Completer<void>();
        bool? answer;
        unawaited(
          showLookConfirm(
            page,
            title: 'Log out?',
            confirmLabel: 'Log out',
            danger: true,
            onConfirm: (_) => work.future,
          ).then((value) => answer = value),
        );
        await _settle(tester);
        focusNodeIn(_action(LookRole.danger)).requestFocus();
        await _settle(tester);
        await tester.sendKeyEvent(LogicalKeyboardKey.select);
        await tester.pump(const Duration(milliseconds: 50));
        expect(find.byType(LookSpinner), findsOneWidget);
        // The remote's selection stays on the waiting button, not on cancel.
        expect(
          FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<LookDialogAction>()?.label,
          'Log out',
        );
        expect(find.byType(LookAlertDialog), findsOneWidget);
        await lookCaptureAfter(tester, 'confirm');
        work.complete();
        await _settle(tester);
        expect(answer, isTrue);
        expect(find.byType(LookAlertDialog), findsNothing);
      });

      testWidgets('the old confirm helper keeps its API on the same buttons', (tester) async {
        final page = await _pump(tester, look);
        var accepted = false;
        unawaited(
          showDefaultAlertDialog(
            page,
            'Restart now?',
            'Playback stops.',
            (context) {
              accepted = true;
              Navigator.of(context).pop();
            },
            'Restart',
            (context) => Navigator.of(context).pop(),
            'Not now',
            danger: false,
          ),
        );
        await _settle(tester);
        expect(find.byType(LookDialogAction), findsNWidgets(2));
        expect(_action(LookRole.plain), findsOneWidget);
        final main = _action(LookRole.primary);
        expect(main, findsOneWidget);
        final walk = await walkDpad(tester);
        walk.expectAllReachable(within: find.byType(LookAlertDialog));
        focusNodeIn(main).requestFocus();
        await _settle(tester);
        await tester.sendKeyEvent(LogicalKeyboardKey.select);
        await _settle(tester);
        expect(accepted, isTrue);
      });

      testWidgets('chips: pick-one chips, a tag chip and drop-down chips, every one in reach', (tester) async {
        var picked = 100;
        var tagged = 0;
        var opened = 0;
        await _pump(
          tester,
          look,
          child: StatefulBuilder(
            builder: (context, setState) => Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 16,
                children: [
                  LookChoiceChips<int>(
                    options: {
                      for (final ms in const [50, 100, 250, 500]) ms: '${ms / 1000}',
                    },
                    selected: picked,
                    onSelected: (value) => setState(() => picked = value),
                  ),
                  Wrap(
                    children: [
                      for (final genre in const ['Drama', 'Comedy'])
                        ChipButton(label: genre, onPressed: () => tagged++),
                    ],
                  ),
                  Row(
                    spacing: 4,
                    children: [
                      PositionProvider(
                        position: PositionContext.first,
                        child: ExpressiveButton(
                          isSelected: true,
                          dropDown: true,
                          icon: const Icon(Icons.sort),
                          label: const Text('Sort by'),
                          onPressed: () => opened++,
                        ),
                      ),
                      PositionProvider(
                        position: PositionContext.last,
                        child: ExpressiveButton(
                          isSelected: false,
                          dropDown: true,
                          label: const Text('Year'),
                          onPressed: () => opened++,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
        expect(tester.takeException(), isNull);
        expect(find.byType(LookChip), findsNWidgets(6));
        // Every chip the same height, the chip size.
        for (final chip in find.byType(LookChip).evaluate()) {
          expect(tester.getSize(find.byWidget(chip.widget)).height, 32);
        }
        expect(tester.getSize(find.byType(ExpressiveButton).first).height, 32);

        focusNodeIn(find.byType(LookChip).first).requestFocus();
        await _settle(tester);
        await lookCaptureAfter(tester, 'chips');
        final walk = await walkDpad(tester);
        walk.expectAllReachable(within: find.byType(Scaffold));

        // Select picks a chip; the chosen one is drawn selected.
        final quarter = find.widgetWithText(LookChip, '0.25');
        focusNodeIn(quarter).requestFocus();
        await _settle(tester);
        await tester.sendKeyEvent(LogicalKeyboardKey.select);
        await _settle(tester);
        expect(picked, 250);
        expect(tester.widget<LookChip>(find.widgetWithText(LookChip, '0.25')).selected, isTrue);
        expect(tester.widget<LookChip>(find.widgetWithText(LookChip, '0.1')).selected, isFalse);

        focusNodeIn(find.widgetWithText(LookChip, 'Comedy')).requestFocus();
        await _settle(tester);
        await tester.sendKeyEvent(LogicalKeyboardKey.select);
        await _settle(tester);
        expect(tagged, 1);

        focusNodeIn(find.widgetWithText(ExpressiveButton, 'Year')).requestFocus();
        await _settle(tester);
        await lookCaptureAfter(tester, 'chips');
        await tester.sendKeyEvent(LogicalKeyboardKey.select);
        await _settle(tester);
        expect(opened, 1);
      });

      testWidgets('dialogs moved onto the panel: rows and buttons of the look, every one in reach', (tester) async {
        final page = await _pump(tester, look);

        // Which collection to go to: rows, and a plain cancel.
        unawaited(
          showDialog(
            context: page,
            builder: (_) => const ContainingCollectionsDialog(
              collections: [(id: 'a', name: 'Alien Collection'), (id: 'b', name: 'Studio Ghibli')],
            ),
          ),
        );
        await _settle(tester);
        expect(tester.takeException(), isNull);
        expect(find.descendant(of: find.byType(LookAlertDialog), matching: find.byType(LookPanel)), findsOneWidget);
        expect(find.byType(LookTile), findsNWidgets(2));
        expect(_action(LookRole.plain), findsOneWidget);
        await lookCaptureAfter(tester, 'dialogs');
        var walk = await walkDpad(tester);
        walk.expectStartsInside(find.byType(LookTile).first);
        walk.expectAllReachable(within: find.byType(LookAlertDialog));
        Navigator.of(page).pop();
        await _settle(tester);

        // The playback type picker: one row per type.
        unawaited(
          showDialog(
            context: page,
            builder: (_) => PlaybackDialogue(
              options: const {PlaybackType.directStream, PlaybackType.transcode},
              onClose: (_) => Navigator.of(page).pop(),
            ),
          ),
        );
        await _settle(tester);
        expect(tester.takeException(), isNull);
        expect(find.byType(LookDialog), findsOneWidget);
        await lookCaptureAfter(tester, 'dialogs');
        walk = await walkDpad(tester);
        walk.expectAllReachable(within: find.byType(LookDialog));
        await tester.sendKeyEvent(LogicalKeyboardKey.select);
        await _settle(tester);
        expect(find.byType(PlaybackDialogue), findsNothing);

        // The passcode pad: round keys of the look, all one kind - clear says
        // what it does with a red mark, not a second accent fill.
        String? pin;
        showPassCodeDialog(page, (value) => pin = value);
        await _settle(tester);
        expect(tester.takeException(), isNull);
        expect(_action(LookRole.secondary), findsNWidgets(12));
        expect(find.byWidgetPredicate((w) => w is LookButton && w.content != null), findsOneWidget);
        await lookCaptureAfter(tester, 'dialogs');
        walk = await walkDpad(tester);
        walk.expectAllReachable(within: find.byType(LookAlertDialog));
        for (final digit in ['1', '2', '3', '4']) {
          focusNodeIn(find.widgetWithText(LookButton, digit)).requestFocus();
          await _settle(tester);
          await tester.sendKeyEvent(LogicalKeyboardKey.select);
          await _settle(tester);
        }
        await tester.pump(const Duration(milliseconds: 400));
        expect(pin, '1234');
      });
    });
  }
}
