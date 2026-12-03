// A dialog that opens before the page under it has built its rows keeps the
// remote: on a slow television the first-run settings dialog lost the focus to
// the home page's first card, which autofocused once it arrived.

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/util/focus_provider.dart';
import 'package:chudder/widgets/shared/tv_dialog_frame.dart';

import 'dpad_walk.dart';

/// A page whose one control arrives late and asks for autofocus.
class _LatePage extends StatefulWidget {
  const _LatePage();

  @override
  State<_LatePage> createState() => _LatePageState();
}

class _LatePageState extends State<_LatePage> {
  bool built = false;

  @override
  void initState() {
    super.initState();
    Future.delayed(const Duration(seconds: 2), () {
      if (mounted) setState(() => built = true);
    });
  }

  @override
  Widget build(BuildContext context) => Center(
        child: built
            ? ElevatedButton(autofocus: true, onPressed: () {}, child: const Text('First card'))
            : const SizedBox.shrink(),
      );
}

void main() {
  testWidgets('a card that autofocuses under an open dialog leaves the focus in the dialog', (tester) async {
    late BuildContext pageContext;
    await pumpDpad(
      tester,
      child: Consumer(builder: (context, ref, _) {
        pageContext = context;
        return const _LatePage();
      }),
    );
    showTvDialog(
      context: pageContext,
      builder: (context) => AlertDialog(
        title: const Text('Use settings from another device?'),
        actions: [
          TextButton(onPressed: () {}, child: const Text('Not now')),
          TextButton(onPressed: () {}, child: const Text('Join')),
        ],
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    expect(_inDialog(), isTrue, reason: 'the dialog takes the focus when it opens');

    // The page's card arrives and autofocuses.
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('First card'), findsOneWidget);
    expect(_inDialog(), isTrue, reason: 'focus went to ${FocusManager.instance.primaryFocus}');
  });

  testWidgets('a poster that autofocuses in a nested navigator under a dialog leaves the focus in the dialog',
      (tester) async {
    // The home page sits on its tab's own navigator, where it is the current
    // route even with the dialog open on the root one.
    late BuildContext rootContext;
    await pumpDpad(
      tester,
      child: Builder(builder: (context) {
        rootContext = context;
        return Navigator(
          onGenerateRoute: (_) => MaterialPageRoute(builder: (_) => const _LatePosterPage()),
        );
      }),
    );
    showTvDialog(
      context: rootContext,
      builder: (context) => AlertDialog(
        title: const Text('Set up this device'),
        actions: [TextButton(onPressed: () {}, child: const Text('Ask me later'))],
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    var changes = 0;
    void count() => changes++;
    FocusManager.instance.addListener(count);
    await tester.pump(const Duration(seconds: 2));
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    FocusManager.instance.removeListener(count);
    expect(find.text('Poster'), findsOneWidget);
    expect(_inDialog(), isTrue, reason: 'focus went to ${FocusManager.instance.primaryFocus}');
    expect(changes, lessThan(10), reason: 'the selection was passed to and fro');
  });
}

/// A home page whose poster arrives late and asks for autofocus, as a row's
/// first card does on a television.
class _LatePosterPage extends StatefulWidget {
  const _LatePosterPage();

  @override
  State<_LatePosterPage> createState() => _LatePosterPageState();
}

class _LatePosterPageState extends State<_LatePosterPage> {
  bool built = false;

  @override
  void initState() {
    super.initState();
    Future.delayed(const Duration(seconds: 1), () {
      if (mounted) setState(() => built = true);
    });
  }

  @override
  Widget build(BuildContext context) => Center(
        child: built
            ? FocusButton(autoFocus: true, onTap: () {}, child: const Text('Poster'))
            : const SizedBox.shrink(),
      );
}

bool _inDialog() {
  final focused = FocusManager.instance.primaryFocus?.context;
  if (focused == null) return false;
  return focused.findAncestorWidgetOfExactType<AlertDialog>() != null;
}
