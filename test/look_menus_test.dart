// The popup menus under every button look: glass draws them as the frosted
// LookPanel the dialogs and sheets are (Material's menu cannot blur, so it
// was a nearly solid slab), never frosted over the playing picture; classic
// and spotlight keep Material's menu in the look's colours. A menu keeps
// Material's behaviour: the value of the item picked, Escape and a tap
// beside it to close, the arrows to move through it.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/look_capture.dart';

import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/screens/shared/default_alert_dialog.dart';
import 'package:chudder/theme.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:chudder/util/poster_defaults.dart';
import 'package:chudder/widgets/shared/enum_selection.dart';
import 'package:chudder/widgets/shared/item_actions.dart';
import 'package:chudder/widgets/shared/look_menu.dart';
import 'package:chudder/widgets/shared/look_panel.dart';

const _size = Size(1280, 800);

AdaptiveLayoutModel _pointerLayout() => const AdaptiveLayoutModel(
  viewSize: ViewSize.desktop,
  layoutMode: LayoutMode.dual,
  inputDevice: InputDevice.pointer,
  platform: TargetPlatform.windows,
  isDesktop: true,
  posterDefaults: PosterDefaults(size: 350, ratio: 0.55),
  controller: {},
  sideBarWidth: 0,
  topBarHeight: 0,
  statusBarHeight: 0,
);

/// A busy page - stripes of colour and words - so a capture shows whether
/// the menu frosts it.
class _BusyPage extends StatelessWidget {
  const _BusyPage({required this.onContext, this.overVideo = false});

  final void Function(BuildContext context) onContext;
  final bool overVideo;

  @override
  Widget build(BuildContext context) {
    const colours = [Colors.pink, Colors.amber, Colors.teal, Colors.indigo, Colors.lime, Colors.deepOrange];
    final page = Stack(
      children: [
        Column(
          children: [
            for (var i = 0; i < 12; i++)
              Expanded(
                child: ColoredBox(
                  color: colours[i % colours.length],
                  child: Center(
                    child: Text(
                      'Something behind the menu $i',
                      style: const TextStyle(fontSize: 28, color: Colors.black),
                    ),
                  ),
                ),
              ),
          ],
        ),
        Align(
          alignment: Alignment.topLeft,
          child: Padding(
            padding: const EdgeInsets.all(40),
            child: Builder(
              builder: (context) {
                onContext(context);
                return const SizedBox(key: Key('anchor'), width: 160, height: 40);
              },
            ),
          ),
        ),
      ],
    );
    return overVideo ? LookPanelBlur(blur: false, child: page) : page;
  }
}

Future<BuildContext> _pump(WidgetTester tester, ButtonLook look, {bool overVideo = false}) async {
  tester.view.physicalSize = _size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final theme = FladderTheme.theme(
    FladderTheme.defaultScheme(Brightness.dark),
    DynamicSchemeVariant.tonalSpot,
    look: look,
  );
  late BuildContext anchor;
  await loadLookCaptureFonts(tester);
  await tester.pumpWidget(
    ProviderScope(
      child: AdaptiveLayout(
        data: _pointerLayout(),
        child: MaterialApp(
          theme: theme,
          darkTheme: theme,
          themeMode: ThemeMode.dark,
          debugShowCheckedModeBanner: false,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: _BusyPage(overVideo: overVideo, onContext: (context) => anchor = context),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  return anchor;
}

Future<void> _settle(WidgetTester tester) => tester.pumpAndSettle();

List<ItemAction> _actions(List<String> picked) => [
  ItemActionButton(label: const Text('Play'), icon: const Icon(Icons.play_arrow), action: () => picked.add('play')),
  ItemActionButton(label: const Text('Add to playlist'), icon: const Icon(Icons.add), action: () => picked.add('add')),
  ItemActionDivider(),
  ItemActionButton(
    label: const Text('Remove'),
    icon: const Icon(Icons.delete_outline),
    danger: true,
    action: () => picked.add('remove'),
  ),
];

/// The menu's panel, if it is a [LookPanel].
Finder get _menuPanel => find.ancestor(of: find.text('Add to playlist'), matching: find.byType(LookPanel));

void main() {
  for (final look in ButtonLook.values) {
    group(look.name, () {
      testWidgets('a picker\'s menu is the look\'s panel and runs the entry picked', (tester) async {
        final anchor = await _pump(tester, look);
        final picked = <String>[];
        showItemActions(anchor, _actions(picked), useIcons: true);
        await _settle(tester);
        await lookCaptureAfter(tester, 'menus');
        expect(tester.takeException(), isNull);
        if (look == ButtonLook.glass) {
          expect(_menuPanel, findsOneWidget, reason: 'the frosted panel every dialog and sheet is');
          expect(
            find.ancestor(of: find.text('Add to playlist'), matching: find.byType(BackdropFilter)),
            findsOneWidget,
            reason: 'glass frosts what is behind the menu',
          );
          expect(tester.getSize(_menuPanel).width, lessThanOrEqualTo(560));
        } else {
          expect(_menuPanel, findsNothing, reason: "Material's menu in the look's colours is this look's panel");
          expect(find.byType(BackdropFilter), findsNothing);
        }
        await tester.tap(find.text('Add to playlist'));
        await _settle(tester);
        expect(picked, ['add']);
        expect(find.text('Add to playlist'), findsNothing, reason: 'closed once picked');
      });

      testWidgets('a menu answers with the value picked, and nothing when dismissed', (tester) async {
        final anchor = await _pump(tester, look);
        Future<String?> open() => showLookMenu<String>(
          context: anchor,
          position: lookMenuPositionAt(const Offset(300, 200)),
          items: const [
            PopupMenuItem(value: 'one', child: Text('One')),
            PopupMenuItem(value: 'two', child: Text('Two')),
          ],
        );

        var answer = open();
        await _settle(tester);
        await tester.tap(find.text('Two'));
        await _settle(tester);
        expect(await answer, 'two');

        // A tap beside it.
        answer = open();
        await _settle(tester);
        await tester.tapAt(const Offset(1200, 750));
        await _settle(tester);
        expect(find.text('One'), findsNothing);
        expect(await answer, isNull);

        // Escape.
        answer = open();
        await _settle(tester);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await _settle(tester);
        expect(find.text('One'), findsNothing);
        expect(await answer, isNull);

        // The arrows into it, Enter to pick.
        answer = open();
        await _settle(tester);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await _settle(tester);
        expect(await answer, 'two');
      });

      testWidgets('over the playing picture nothing frosts: menus and dialogs', (tester) async {
        final anchor = await _pump(tester, look, overVideo: true);
        showItemActions(anchor, _actions([]), useIcons: true);
        await _settle(tester);
        await lookCaptureAfter(tester, 'menus');
        expect(find.byType(BackdropFilter), findsNothing, reason: 'a live blur over video is redone every frame');
        if (look == ButtonLook.glass) {
          expect(_menuPanel, findsOneWidget, reason: 'the pane without the blur');
        }
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await _settle(tester);

        showDefaultAlertDialog(
          anchor,
          'Stop playing?',
          null,
          (context) => Navigator.of(context).pop(),
          'Stop',
          (context) => Navigator.of(context).pop(),
          'Cancel',
        );
        await _settle(tester);
        expect(find.byType(LookPanel), findsOneWidget);
        expect(find.byType(BackdropFilter), findsNothing, reason: 'carried into the dialog, as the theme is');
      });

      testWidgets('a long entry stops at a menu\'s width', (tester) async {
        final anchor = await _pump(tester, look);
        showLookMenu<void>(
          context: anchor,
          position: lookMenuPositionAt(const Offset(100, 100)),
          items: [
            ItemActionButton(
              label: Text('A very long entry ' * 12, maxLines: 1, overflow: TextOverflow.ellipsis),
            ).toPopupMenuItem(),
          ],
        );
        await _settle(tester);
        expect(tester.takeException(), isNull);
        final menu = look == ButtonLook.glass
            ? find.ancestor(of: find.textContaining('A very long entry'), matching: find.byType(LookPanel))
            : find.ancestor(of: find.textContaining('A very long entry'), matching: find.byType(Material)).first;
        expect(tester.getSize(menu).width, lessThanOrEqualTo(560));
      });
    });
  }
}
