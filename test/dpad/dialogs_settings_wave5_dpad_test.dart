// Wave 5's dialogs and settings: what the second reviews found, each kept
// fixed - a number field wide enough for its number, a settings group that is
// one card, a row that opens something saying so, a menu opened by remote
// starting on its first entry, the current playback type marked, a login QR
// code a camera can read and the language picker showing what Enter takes.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iconsax_plus/iconsax_plus.dart';
import 'package:pretty_qr_code/pretty_qr_code.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/models/account_model.dart';
import 'package:chudder/models/credentials_model.dart';
import 'package:chudder/models/playback/playback_options_dialogue.dart';
import 'package:chudder/models/video_stream_model.dart';
import 'package:chudder/screens/control_panel/widgets/auth_link_dialog.dart';
import 'package:chudder/screens/settings/settings_list_tile.dart';
import 'package:chudder/screens/settings/settings_scaffold.dart';
import 'package:chudder/screens/settings/widgets/settings_label_divider.dart';
import 'package:chudder/screens/settings/widgets/settings_list_group.dart';
import 'package:chudder/screens/shared/input_fields.dart';
import 'package:chudder/theme.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/widgets/shared/language_picker.dart';
import 'package:chudder/widgets/shared/look_choice_row.dart';
import 'package:chudder/widgets/shared/look_icon_button.dart';
import 'package:chudder/widgets/shared/look_panel.dart';
import 'package:chudder/widgets/shared/look_tile.dart';
import 'package:chudder/widgets/shared/modal_bottom_sheet.dart';

import '../helpers/look_capture.dart';
import 'dpad_fakes.dart';
import 'dpad_walk.dart';

Widget _focused() {
  final context = FocusManager.instance.primaryFocus?.context;
  return context == null ? const SizedBox() : context.widget;
}

bool _focusInside(Finder finder) {
  final focused = FocusManager.instance.primaryFocus?.context;
  if (focused == null) return false;
  final targets = finder.evaluate().toSet();
  var inside = targets.contains(focused);
  (focused as Element).visitAncestorElements((element) {
    if (targets.contains(element)) inside = true;
    return !inside;
  });
  return inside;
}

void main() {
  testWidgets('a number field is as wide as its number and unit: "30 Seconds" is not cut to "3C"', (tester) async {
    await pumpDpad(
      tester,
      size: const Size(1280, 800),
      child: Center(
        child: SizedBox(
          width: 600,
          child: SettingsListTile(
            label: const Text('Skip forward length'),
            trailing: IntInputField(
              suffix: 'Seconds',
              controller: TextEditingController(text: '30'),
            ),
          ),
        ),
      ),
    );
    final editable = tester.state<EditableTextState>(find.byType(EditableText)).renderEditable;
    expect(
      editable.size.width,
      greaterThanOrEqualTo(editable.getMaxIntrinsicWidth(double.infinity)),
      reason: 'the digits get all the room they need',
    );
    // Room for four digits, not only these two.
    final field = tester.getSize(find.byType(IntInputField));
    expect(field.width, greaterThan(editable.getMaxIntrinsicWidth(double.infinity) * 2));
    await lookCaptureAfter(tester, 'wave5');
  });

  testWidgets('a settings group is one card: its pieces meet flush, as wide as the page', (tester) async {
    await pumpDpad(
      tester,
      size: const Size(1280, 800),
      child: Builder(
        builder: (context) => SettingsScaffold(
          label: 'Page',
          itemSpacing: 12,
          items: [
            ...settingsListGroup(context, const SettingsLabelDivider(label: 'Group'), [
              SettingsListTile(label: const Text('One'), onTap: () {}),
              SettingsListTile(label: const Text('Two'), onTap: () {}),
            ]),
            ...settingsListGroup(context, null, [SettingsListTile(label: const Text('Three'), onTap: () {})]),
          ],
        ),
      ),
    );
    final pieces = [
      tester.getRect(find.byType(SettingsListGroupTitle)),
      ...find.byType(SettingsListChild).evaluate().map((e) => tester.getRect(find.byWidget(e.widget))),
    ];
    expect(pieces, hasLength(4));
    for (final piece in pieces) {
      expect(piece.width, closeTo(pieces.first.width, 0.5), reason: 'one width, not shrunk to the words');
    }
    expect(pieces[1].top, closeTo(pieces[0].bottom, 0.5), reason: 'the title joins its rows');
    expect(pieces[2].top, closeTo(pieces[1].bottom, 0.5), reason: 'the rows join each other');
    expect(pieces[3].top - pieces[2].bottom, closeTo(6, 0.5), reason: 'the page\'s spacing stays between groups');
    await lookCaptureAfter(tester, 'wave5');
  });

  testWidgets('a settings row that opens something says so with a chevron; a place in the list does not', (
    tester,
  ) async {
    await pumpDpad(
      tester,
      size: const Size(1280, 800),
      child: ListView(
        children: [
          SettingsListTile(label: const Text('Path'), subLabel: const Text('Not set'), onTap: () {}),
          SettingsListTile(label: const Text('Player'), icon: Icons.play_arrow, onTap: () {}),
          SettingsListTile(label: const Text('With a value'), onTap: () {}, trailing: const Text('Value')),
        ],
      ),
    );
    Finder chevronIn(String label) => find.descendant(
      of: find.ancestor(of: find.text(label), matching: find.byType(SettingsListTile)),
      matching: find.byIcon(IconsaxPlusLinear.arrow_right_3),
    );
    expect(chevronIn('Path'), findsOneWidget);
    expect(chevronIn('Player'), findsNothing);
    expect(chevronIn('With a value'), findsNothing);
  });

  testWidgets('a sheet opened by remote starts on its first entry, not on the close in its corner', (tester) async {
    await openDpad(
      tester,
      (context) => showLookModalBottomSheet<void>(
        context: context,
        builder: (context) => LookSheet(
          title: 'More options',
          child: ListView(
            shrinkWrap: true,
            children: [
              LookTile(title: const Text('Rename'), onTap: () {}),
              LookTile(title: const Text('Remove'), onTap: () {}),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(LookCloseButton), findsOneWidget, reason: 'a remote has its way out');
    expect(_focusInside(find.widgetWithText(LookTile, 'Rename')), isTrue, reason: 'focus is on ${_focused()}');
    final walk = await walkDpad(tester);
    walk.expectAllReachable(within: find.byType(LookSheet));
  });

  testWidgets('a dialog whose only stop is its close still starts on the close', (tester) async {
    await openDpad(
      tester,
      (context) => showLookModalBottomSheet<void>(
        context: context,
        builder: (context) => const LookSheet(title: 'Nothing here', child: SizedBox(height: 40)),
      ),
    );
    await tester.pumpAndSettle();
    expect(_focusInside(find.byType(LookCloseButton)), isTrue);
  });

  testWidgets('the playback type picker marks how it plays now and starts there', (tester) async {
    await openDpad(
      tester,
      (context) => showPlaybackTypeSelection(
        context: context,
        options: const {PlaybackType.directStream, PlaybackType.transcode},
        current: PlaybackType.transcode,
      ),
    );
    await tester.pumpAndSettle();
    final transcode = find.widgetWithText(LookTile, 'Transcode');
    expect(tester.widget<LookTile>(transcode).selected, isTrue);
    expect(tester.widget<LookTile>(find.widgetWithText(LookTile, 'Direct')).selected, isFalse);
    expect(
      find.descendant(of: transcode, matching: find.byWidgetPredicate((w) => w is LookStateMark && w.value == true)),
      findsOneWidget,
    );
    expect(_focusInside(transcode), isTrue, reason: 'the remote lands on the current choice');
    expect(find.byType(LookPanelHeader), findsOneWidget, reason: 'the panels\' one header');
    await lookCaptureAfter(tester, 'wave5');
  });

  testWidgets('the login QR code is black on a white tile in every look', (tester) async {
    await openDpad(
      tester,
      (context) => openAuthLinkDialog(
        context,
        serverUrl: 'https://media.example.com',
        user: AccountModel(
          name: 'admin',
          id: 'user',
          avatar: '',
          lastUsed: DateTime(2026),
          credentials: CredentialsModel.internal(),
        ),
      ),
    );
    // What is painted, read back: the paper in the quiet zone white, the
    // corner finder's outer ring black - not the accent, not white on dark.
    final qr = find.byType(PrettyQrView);
    final rect = tester.getRect(qr);
    var boundary = tester.renderObject(qr);
    while (!boundary.isRepaintBoundary) {
      boundary = boundary.parent!;
    }
    final origin = (boundary as RenderBox).localToGlobal(Offset.zero);
    final pixels = await tester.runAsync(() async {
      final image = await captureImage(tester.element(qr));
      final data = await image.toByteData();
      return (data!, image.width);
    });
    Color at(Offset global) {
      final (data, width) = pixels!;
      final p = global - origin;
      final i = (p.dy.round() * width + p.dx.round()) * 4;
      return Color.fromARGB(data.getUint8(i + 3), data.getUint8(i), data.getUint8(i + 1), data.getUint8(i + 2));
    }

    expect(at(rect.topLeft + const Offset(6, 6)), const Color(0xFFFFFFFF), reason: 'white paper round the code');
    expect(at(rect.topLeft + const Offset(26, 26)), const Color(0xFF000000), reason: 'black modules');
    expect(find.byType(LookPanelHeader), findsOneWidget, reason: 'one header: title and close on one line');
    expect(find.byType(LookCloseButton), findsOneWidget);
    await lookCaptureAfter(tester, 'wave5');
  });

  testWidgets('the language picker: what Enter takes wears a wash, the names start under the typed words', (
    tester,
  ) async {
    late BuildContext page;
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await loadLookCaptureFonts(tester);
    final theme = FladderTheme.theme(FladderTheme.defaultScheme(Brightness.dark), DynamicSchemeVariant.tonalSpot);
    // A keyboard in hand, so what is typed goes straight into the field.
    await tester.pumpWidget(
      ProviderScope(
        overrides: playerFakes,
        child: AdaptiveLayout(
          data: dpadLayout(const Size(1280, 800)).copyWith(inputDevice: InputDevice.pointer, television: false),
          child: MaterialApp(
            theme: theme,
            darkTheme: theme,
            themeMode: ThemeMode.dark,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: Builder(
                builder: (context) {
                  page = context;
                  return const SizedBox.expand();
                },
              ),
            ),
          ),
        ),
      ),
    );
    showLanguagePicker(
      page,
      cultures: const [
        CultureDto(displayName: 'English', twoLetterISOLanguageName: 'en', threeLetterISOLanguageName: 'eng'),
        CultureDto(displayName: 'French', twoLetterISOLanguageName: 'fr', threeLetterISOLanguageName: 'fre'),
      ],
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText), 'fre');
    await tester.pumpAndSettle();
    final row = find.widgetWithText(LookChoiceRow, 'French');
    expect(row, findsOneWidget);
    final look = ButtonLookData.of(tester.element(row));
    expect(
      find.ancestor(
        of: row,
        matching: find.byWidgetPredicate(
          (w) => w is Stack && w.children.length == 2 && w.children.last is LookChoiceRow,
        ),
      ),
      findsOneWidget,
      reason: 'the top match is marked while something is typed',
    );
    expect(
      find.descendant(
        of: find.ancestor(of: row, matching: find.byType(Stack)).first,
        matching: find.byWidgetPredicate(
          (w) => w is DecoratedBox && (w.decoration as BoxDecoration?)?.color == look.hoverWash,
        ),
      ),
      findsOneWidget,
    );
    final typed = tester.getRect(find.byType(EditableText));
    final name = tester.getRect(find.text('French'));
    expect((name.left - typed.left).abs(), lessThanOrEqualTo(2), reason: 'one left edge for the words');
    await lookCaptureAfter(tester, 'wave5');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
  });
}
