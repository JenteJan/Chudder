// The shared widgets' own bugs, each pinned by what went wrong: a confirm
// that could be closed while its action ran (and then closed the page under
// it), a waiting button a synchronous throw escaped, a date picker that
// asserted on today's date and never returned on iOS, and the sheet's
// overscroll listener that looked up a route on every frame of every scroll.

import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/screens/shared/default_alert_dialog.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:chudder/util/poster_defaults.dart';
import 'package:chudder/widgets/shared/adaptive_date_picker.dart';
import 'package:chudder/widgets/shared/filled_button_await.dart';
import 'package:chudder/widgets/shared/look_icon_button.dart';
import 'package:chudder/widgets/shared/look_panel.dart';
import 'package:chudder/widgets/shared/modal_bottom_sheet.dart';

import 'package:chudder/widgets/shared/look_spinner.dart';
Widget _app({required Widget home, TargetPlatform? platform, InputDevice input = InputDevice.touch}) => ProviderScope(
      child: AdaptiveLayout(
        data: AdaptiveLayoutModel(
          viewSize: ViewSize.phone,
          layoutMode: LayoutMode.single,
          inputDevice: input,
          platform: platform ?? TargetPlatform.android,
          isDesktop: false,
          posterDefaults: const PosterDefaults(size: 350, ratio: 0.55),
          controller: const {},
          sideBarWidth: 0,
          topBarHeight: 0,
          statusBarHeight: 0,
        ),
        child: MaterialApp(
          theme: ThemeData(platform: platform),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => SheetOverscrollDismiss(child: child!),
          home: home,
        ),
      ),
    );

Future<BuildContext> _pumpPage(
  WidgetTester tester, {
  TargetPlatform? platform,
  InputDevice input = InputDevice.touch,
}) async {
  late BuildContext page;
  await tester.pumpWidget(_app(
    platform: platform,
    input: input,
    home: Scaffold(body: Builder(builder: (context) {
      page = context;
      return const SizedBox.expand();
    })),
  ));
  return page;
}

void main() {
  group('showLookConfirm', () {
    testWidgets('cannot be closed while its action runs, and closes only itself after', (tester) async {
      final home = await _pumpPage(tester);
      // A page over home, the confirm over that: the page is what a stray
      // second pop took away.
      unawaited(Navigator.of(home).push(MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('details page')),
      )));
      await tester.pumpAndSettle();
      final page = tester.element(find.text('details page'));

      final work = Completer<void>();
      bool? answer;
      unawaited(showLookConfirm(
        page,
        title: 'Delete?',
        confirmLabel: 'Delete',
        onConfirm: (_) => work.future,
      ).then((value) => answer = value));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Delete').last);
      await tester.pump();

      // Back, the barrier and cancel all do nothing while it works.
      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.tapAt(const Offset(5, 5));
      await tester.pump();
      await tester.tap(find.text('Cancel'));
      await tester.pump();
      expect(find.text('Delete?'), findsOneWidget);
      expect(answer, isNull);

      work.complete();
      await tester.pumpAndSettle();
      expect(find.text('Delete?'), findsNothing);
      expect(answer, isTrue);
      expect(find.text('details page'), findsOneWidget);
    });

    testWidgets('a route pushed over it while it works is not the one its close takes', (tester) async {
      final page = await _pumpPage(tester);
      final work = Completer<void>();
      unawaited(showLookConfirm(
        page,
        title: 'Delete?',
        confirmLabel: 'Delete',
        onConfirm: (dialogContext) {
          Navigator.of(dialogContext).push(MaterialPageRoute<void>(
            builder: (_) => const Scaffold(body: Text('pushed over')),
          ));
          return work.future;
        },
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete').last);
      await tester.pumpAndSettle();
      expect(find.text('pushed over'), findsOneWidget);

      work.complete();
      await tester.pumpAndSettle();
      expect(find.text('pushed over'), findsOneWidget);
    });

    testWidgets('stays open when its action throws', (tester) async {
      final page = await _pumpPage(tester);
      bool? answer;
      unawaited(showLookConfirm(
        page,
        title: 'Delete?',
        confirmLabel: 'Delete',
        onConfirm: (_) async => throw StateError('server said no'),
      ).then((value) => answer = value));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete').last);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Delete?'), findsOneWidget);
      expect(answer, isNull);
      // And can still be cancelled.
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(answer, isFalse);
    });
  });

  testWidgets('LookAwaitButton keeps a synchronous throw inside the button', (tester) async {
    var pressed = 0;
    await tester.pumpWidget(_app(
      home: Scaffold(
        body: Center(
          child: LookAwaitButton(
            role: LookRole.primary,
            onTap: () {
              pressed++;
              throw StateError('thrown before any future');
            },
            child: const Text('Save'),
          ),
        ),
      ),
    ));
    await tester.tap(find.byType(LookAwaitButton));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(pressed, 1);
    // And it is not left spinning: a second press runs it again.
    await tester.tap(find.byType(LookAwaitButton));
    await tester.pump();
    expect(pressed, 2);
    expect(find.byType(LookSpinner), findsNothing);
  });

  group('showAdaptiveDatePicker', () {
    testWidgets('opens on today without asserting', (tester) async {
      final page = await _pumpPage(tester);
      unawaited(showAdaptiveDatePicker(page));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(DatePickerDialog), findsOneWidget);
    });

    testWidgets('a date out of the range opens at its edge', (tester) async {
      final page = await _pumpPage(tester);
      unawaited(showAdaptiveDatePicker(page, initialDateTime: DateTime(2300)));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(DatePickerDialog), findsOneWidget);
    });

    testWidgets('iOS answers once the sheet is closed, with the date turned to', (tester) async {
      final page = await _pumpPage(tester, platform: TargetPlatform.iOS);
      DateTime? picked;
      var done = false;
      unawaited(showAdaptiveDatePicker(page, initialDateTime: DateTime(2020, 6, 15)).then((value) {
        picked = value;
        done = true;
      }));
      await tester.pumpAndSettle();
      expect(find.byType(CupertinoDatePicker), findsOneWidget);
      expect(done, isFalse);

      // Turn the year wheel up one.
      await tester.drag(find.text('2020'), const Offset(0, -40), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(done, isFalse);

      Navigator.of(tester.element(find.byType(CupertinoDatePicker))).pop();
      await tester.pumpAndSettle();
      expect(done, isTrue);
      expect(picked, isNotNull);
      expect(picked!.year, isNot(2020));
    });
  });

  group('SheetOverscrollDismiss', () {
    testWidgets('a row scrolled sideways inside a sheet leaves it open', (tester) async {
      final page = await _pumpPage(tester);
      unawaited(showModalBottomSheet<void>(
        context: page,
        builder: (context) => ListView(
          physics: const ClampingScrollPhysics(),
          children: [
            SizedBox(
              height: 120,
              child: ListView(
                scrollDirection: Axis.horizontal,
                physics: const ClampingScrollPhysics(),
                children: [for (var i = 0; i < 20; i++) SizedBox(width: 100, child: Text('Card $i'))],
              ),
            ),
            for (var i = 0; i < 30; i++) ListTile(title: Text('Row $i')),
          ],
        ),
      ));
      await tester.pumpAndSettle();
      // Pulled past its start sideways, and down-and-sideways on the row.
      await tester.drag(find.text('Card 1'), const Offset(300, 0));
      await tester.pumpAndSettle();
      await tester.drag(find.text('Card 1'), const Offset(200, 10));
      await tester.pumpAndSettle();
      expect(find.text('Row 0'), findsOneWidget);
    });

    testWidgets('a page scroll looks the route up once a gesture, not once a frame', (tester) async {
      await tester.pumpWidget(_app(
        home: Scaffold(
          body: ListView(children: [for (var i = 0; i < 200; i++) ListTile(title: Text('Row $i'))]),
        ),
      ));
      SheetOverscrollDismiss.debugRouteLookups = 0;
      final gesture = await tester.startGesture(tester.getCenter(find.text('Row 3')));
      for (var i = 0; i < 30; i++) {
        await gesture.moveBy(const Offset(0, -20));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await gesture.up();
      await tester.pumpAndSettle();
      expect(SheetOverscrollDismiss.debugRouteLookups, lessThanOrEqualTo(2));
    });
  });

  testWidgets('a dialog whose content scrolls itself keeps its own list, bounded', (tester) async {
    final page = await _pumpPage(tester);
    unawaited(showDialog<void>(
      context: page,
      builder: (_) => LookAlertDialog(
        title: const Text('Pick'),
        contentScrolls: true,
        contentPadding: EdgeInsets.zero,
        content: ListView(children: [for (var i = 0; i < 100; i++) ListTile(title: Text('Item $i'))]),
      ),
    ));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    // The list is the only scroll view: the dialog did not wrap it in one.
    expect(find.byType(SingleChildScrollView), findsNothing);
    await tester.drag(find.text('Item 3'), const Offset(0, -400));
    await tester.pumpAndSettle();
    expect(find.text('Item 0'), findsNothing);
    // Within the default width.
    expect(tester.getSize(find.byType(LookPanel)).width, lessThanOrEqualTo(560));
  });

  testWidgets('a wider dialog can ask for its own constraints', (tester) async {
    final page = await _pumpPage(tester);
    unawaited(showDialog<void>(
      context: page,
      builder: (_) => const LookAlertDialog(
        title: Text('Wide'),
        constraints: BoxConstraints(minWidth: 700, maxWidth: 760),
        content: Text('x'),
      ),
    ));
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(LookPanel)).width, greaterThanOrEqualTo(700));
  });

  testWidgets('a titled sheet has one header line: the title and, on a remote, the close beside it', (tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final page = await _pumpPage(tester, input: InputDevice.dPad);
    unawaited(showLookModalBottomSheet<void>(
      context: page,
      builder: (_) => LookSheet(
        title: 'Links',
        child: ListView(shrinkWrap: true, children: const [ListTile(title: Text('Open in IMDb'))]),
      ),
    ));
    await tester.pumpAndSettle();
    final title = tester.getRect(find.text('Links'));
    final close = tester.getRect(find.byType(LookCloseButton));
    expect((title.center.dy - close.center.dy).abs(), lessThan(4));
    expect(close.top, lessThan(tester.getRect(find.text('Open in IMDb')).top));
    // The header is one row of its height above the first row.
    expect(tester.getRect(find.text('Open in IMDb')).top - title.top, lessThan(LookPanelHeader.height + 20));
  });

  testWidgets('an untitled sheet at a desk has no empty band above its first row', (tester) async {
    final page = await _pumpPage(tester, input: InputDevice.pointer);
    unawaited(showLookModalBottomSheet<void>(
      context: page,
      builder: (_) => LookSheet(
        child: ListView(shrinkWrap: true, children: const [ListTile(title: Text('Rename'))]),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.byType(LookCloseButton), findsNothing);
    final panel = tester.getRect(find.byType(LookPanel));
    expect(tester.getRect(find.byType(ListTile)).top - panel.top, lessThanOrEqualTo(12));
  });
}
