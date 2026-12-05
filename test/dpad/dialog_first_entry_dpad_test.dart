// A menu opened on a television shows its selection at once: on the first
// entry, not on nothing until the first press (which then went to the close in
// the corner). On the television the film's ⋯ menu opened that way, its rows
// a frame behind the frame that placed the selection.

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/widgets/shared/tv_dialog_frame.dart';

import 'dpad_walk.dart';

/// A menu whose entries arrive a moment after it opens.
class _LateMenu extends StatefulWidget {
  const _LateMenu({this.replaceAfter});

  /// When set, the entries are swapped for new ones this long after they came.
  final Duration? replaceAfter;

  @override
  State<_LateMenu> createState() => _LateMenuState();
}

class _LateMenuState extends State<_LateMenu> {
  int generation = 0;

  @override
  void initState() {
    super.initState();
    Future.delayed(const Duration(milliseconds: 250), () {
      if (mounted) setState(() => generation = 1);
      final again = widget.replaceAfter;
      if (again != null) {
        Future.delayed(again, () {
          if (mounted) setState(() => generation = 2);
        });
      }
    });
  }

  @override
  Widget build(BuildContext context) => Dialog(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final name in ['Favourite', 'Played'])
          if (generation > 0) TextButton(key: ValueKey('$name $generation'), onPressed: () {}, child: Text(name)),
      ],
    ),
  );
}

FocusNode? get _focused => FocusManager.instance.primaryFocus;

String? _focusedLabel() {
  // The frame's own scope holds the selection on no entry at all.
  if (_focused is FocusScopeNode) return null;
  final context = _focused?.context;
  if (context == null) return null;
  final text = find.descendant(of: find.byWidget(context.widget), matching: find.byType(Text));
  return text.evaluate().isEmpty ? null : (text.evaluate().first.widget as Text).data;
}

void main() {
  Future<void> open(WidgetTester tester, Widget menu) async {
    late BuildContext pageContext;
    await pumpDpad(
      tester,
      child: Consumer(
        builder: (context, ref, _) {
          pageContext = context;
          return Center(
            child: ElevatedButton(autofocus: true, onPressed: () {}, child: const Text('More')),
          );
        },
      ),
    );
    showTvDialog(context: pageContext, builder: (_) => menu);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  testWidgets('entries that come after the menu opened get the selection', (tester) async {
    await open(tester, const _LateMenu());
    expect(_focusedLabel(), 'Favourite', reason: 'focus is on $_focused');
  });

  testWidgets('an entry rebuilt away under the selection hands it to the first entry', (tester) async {
    await open(tester, const _LateMenu(replaceAfter: Duration(milliseconds: 300)));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byKey(const ValueKey('Favourite 2')), findsOneWidget);
    expect(_focusedLabel(), 'Favourite', reason: 'focus is on $_focused');
  });
}
