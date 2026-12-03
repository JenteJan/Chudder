// The settings screen by remote: up and down stay in the column they start
// in, and a list of options opened from a row starts on its first option.
//
// On a television down from "Max concurrent downloads" jumped into the
// settings list beside the page - a group's heading left a gap under it, and
// the list's next row was nearer than the page's - so nothing below it on the
// page could be reached. The Layout sizes options opened with nothing
// selected and the first press did nothing.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/util/focus_provider.dart';
import 'package:chudder/util/option_dialogue.dart';
import 'package:chudder/widgets/shared/sortable_item_list.dart';
import 'package:chudder/widgets/navigation_scaffold/components/navigation_body.dart';

import 'dpad_walk.dart';

Widget _row(String label, {double height = 56}) => SizedBox(
      height: height,
      child: TextButton(onPressed: () {}, child: Text(label)),
    );

void main() {
  testWidgets('down from the page goes on down the page, past a heading, not into the list', (tester) async {
    await pumpDpad(
      tester,
      child: FocusTraversalGroup(
        policy: GlobalFallbackTraversalPolicy(),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: DpadPane(
                child: Column(children: [_row('Chudder', height: 120), _row('Control panel', height: 120)]),
              ),
            ),
            Expanded(
              child: DpadPane(
                child: Column(children: [
                  _row('Max concurrent downloads', height: 100),
                  // A group's heading and gap: the list's next row is nearer.
                  const SizedBox(height: 80, child: Text('Lockscreen')),
                  _row('Time-out'),
                ]),
              ),
            ),
          ],
        ),
      ),
    );
    Focus.of(tester.element(find.text('Max concurrent downloads'))).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus, Focus.of(tester.element(find.text('Time-out'))));

    // And the list stays a list: down from its first row is its second.
    Focus.of(tester.element(find.text('Chudder'))).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus, Focus.of(tester.element(find.text('Control panel'))));

    // Sideways still crosses between them.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    final focused = FocusManager.instance.primaryFocus?.context;
    expect(focused?.findAncestorWidgetOfExactType<DpadPane>(), isNot(Focus.of(tester.element(find.text('Chudder'))).context?.findAncestorWidgetOfExactType<DpadPane>()));
  });

  testWidgets('a list of options opened by remote starts on its first option', (tester) async {
    await openDpad(
      tester,
      (context) => openMultiSelectOptions<String>(
        context,
        label: 'Layout sizes',
        items: const ['Phone', 'Tablet', 'Desktop', 'Television'],
        selected: const ['Phone'],
        allowMultiSelection: true,
        itemBuilder: (item, selected, tap) => CheckboxListTile(
          value: selected,
          title: Text(item),
          onChanged: (_) => tap(),
        ),
      ),
    );
    final walk = await walkDpad(tester);
    walk.expectStartsInside(find.byType(Dialog));
    walk.expectAllReachable(within: find.byType(Dialog));
  });

  testWidgets('an autofocused entry built again later does not take the selection made meanwhile', (tester) async {
    // A lazily built list throws its first entry away as it scrolls off and
    // builds it afresh coming back: up the settings list, "Chudder" took the
    // selection from the entry the press had just landed on.
    final shown = ValueNotifier(true);
    await pumpDpad(
      tester,
      child: ValueListenableBuilder<bool>(
        valueListenable: shown,
        builder: (context, show, _) => Column(children: [
          SizedBox(
            height: 60,
            child: show ? FocusButton(autoFocus: true, onTap: () {}, child: const Text('Chudder')) : null,
          ),
          SizedBox(height: 60, child: FocusButton(onTap: () {}, child: const Text('About'))),
        ]),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<SizedBox>(), isNotNull);
    Focus.of(tester.element(find.text('About'))).requestFocus();
    await tester.pump();
    shown.value = false;
    await tester.pump();
    shown.value = true;
    await tester.pump();
    await tester.pump();
    expect(FocusManager.instance.primaryFocus, Focus.of(tester.element(find.text('About'))));
  });

  testWidgets('up and down a long page through a reorderable list, every row on the way is reached', (tester) async {
    // The Profile page's library order: a list laid out whole inside the
    // page, a scroller of its own. Up from its first checkbox stopped dead,
    // the page never scrolled on, and everything above it was out of reach.
    Widget tile(String label) => SizedBox(height: 120, child: TextButton(onPressed: () {}, child: Text(label)));
    await pumpDpad(
      tester,
      child: FocusTraversalGroup(
        policy: GlobalFallbackTraversalPolicy(),
        child: ListView(children: [
          for (var i = 0; i < 12; i++) tile('Above $i'),
          SortableItemList<String>(
            items: const ['Movies', 'Shows', 'Music', 'Books', 'Photos'],
            included: const ['Movies', 'Shows'],
            itemBuilder: Text.new,
            onReorder: (_) {},
            onIncludeChange: (_) {},
          ),
          for (var i = 0; i < 12; i++) tile('Below $i'),
        ]),
      ),
    );
    Focus.of(tester.element(find.text('Above 0'))).requestFocus();
    await tester.pumpAndSettle();
    final seen = <String>{};
    String? label() {
      final focused = FocusManager.instance.primaryFocus?.context;
      if (focused == null) return null;
      final text = focused.findAncestorWidgetOfExactType<TextButton>()?.child;
      return text is Text ? text.data : null;
    }

    for (var i = 0; i < 80 && label() != 'Below 11'; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      if (label() != null) seen.add(label()!);
    }
    expect(label(), 'Below 11', reason: 'down got as far as $seen');
    seen.clear();
    for (var i = 0; i < 80 && label() != 'Above 0'; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      if (label() != null) seen.add(label()!);
    }
    expect(label(), 'Above 0', reason: 'up got as far as $seen');
    expect(seen, containsAll([for (var i = 0; i < 12; i++) 'Above $i']));
  });

  testWidgets('left from a page lands on its own entry in the list, not the one level with the row', (tester) async {
    await pumpDpad(
      tester,
      child: FocusTraversalGroup(
        policy: GlobalFallbackTraversalPolicy(),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: DpadPane(
                child: Column(children: [
                  _row('Chudder', height: 100),
                  _row('Control panel', height: 100),
                  DpadPaneEntry(current: true, child: _row('Profile', height: 100)),
                  _row('Player', height: 100),
                ]),
              ),
            ),
            Expanded(
              child: DpadPane(child: Column(children: [_row('App lock', height: 100), _row('Password')])),
            ),
          ],
        ),
      ),
    );
    Focus.of(tester.element(find.text('App lock'))).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus, Focus.of(tester.element(find.text('Profile'))));
    // Right goes back into the page; up and down in the list stay geometric.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus, Focus.of(tester.element(find.text('Control panel'))));
  });

  testWidgets('up and down never step into a copy of the page hidden under the one in front', (tester) async {
    // Settings opened from the profile picture lie over Home, whose Settings
    // tab keeps its own list on the tab's navigator - a route that is still
    // that navigator's current one. Every other press went into it.
    Widget list(String prefix, double offset) => FocusTraversalGroup(
          policy: GlobalFallbackTraversalPolicy(),
          child: Padding(
            padding: EdgeInsets.only(top: offset),
            child: Column(children: [for (var i = 0; i < 5; i++) _row('$prefix $i', height: 100)]),
          ),
        );
    late BuildContext rootContext;
    await pumpDpad(
      tester,
      child: Builder(builder: (context) {
        rootContext = context;
        return Navigator(onGenerateRoute: (_) => MaterialPageRoute(builder: (_) => list('Hidden', 50)));
      }),
    );
    Navigator.of(rootContext, rootNavigator: true)
        // Not opaque, as the app's own page routes are not: the page under
        // stays laid out.
        .push(PageRouteBuilder(opaque: false, pageBuilder: (_, _, _) => Material(child: list('Front', 0))));
    await tester.pumpAndSettle();
    Focus.of(tester.element(find.text('Front 0'))).requestFocus();
    await tester.pump();
    for (var i = 1; i < 5; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus, Focus.of(tester.element(find.text('Front $i'))));
    }
  });

  testWidgets('rows whose focus boxes overlap, and a selection drawn larger, do not make up and down skip a row', (tester) async {
    await pumpDpad(
      tester,
      child: FocusTraversalGroup(
        policy: GlobalFallbackTraversalPolicy(),
        child: Column(children: [for (var i = 0; i < 6; i++) _ZoomRow('Row $i')]),
      ),
    );
    Focus.of(tester.element(find.text('Row 0'))).requestFocus();
    await tester.pumpAndSettle();
    for (var i = 1; i < 6; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus, Focus.of(tester.element(find.text('Row $i'))));
    }
    for (var i = 4; i >= 0; i--) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus, Focus.of(tester.element(find.text('Row $i'))));
    }
  });
}

/// A row that grows by a third while selected, the way rows do on a television.
class _ZoomRow extends StatefulWidget {
  const _ZoomRow(this.label);
  final String label;

  @override
  State<_ZoomRow> createState() => _ZoomRowState();
}

class _ZoomRowState extends State<_ZoomRow> {
  bool focused = false;

  @override
  // 48 apart, but the focus box 62 tall, as the settings list's rows are on
  // a television: each overlaps the next even before the selection grows.
  Widget build(BuildContext context) => SizedBox(
        height: 48,
        child: OverflowBox(
          maxHeight: 62,
          minHeight: 62,
          child: Transform.scale(
            scale: focused ? 1.3 : 1,
            child: Focus(
              onFocusChange: (value) => setState(() => focused = value),
              child: SizedBox(height: 62, child: Center(child: Text(widget.label))),
            ),
          ),
        ),
      );
}
