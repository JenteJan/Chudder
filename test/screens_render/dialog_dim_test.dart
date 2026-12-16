// A dialog dims the whole window as one: the page, the side bar, the
// window's title bar and the mini player. The bar and the title bar used to
// be left out (the side bar so the app's way around stayed in sight), and a
// dialog read as a dark box in a bright frame. The title bar keeps working
// over a dialog, and a remote stays inside it.

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/screens/shared/default_title_bar.dart';
import 'package:chudder/theme/modal_scrim.dart';
import 'package:chudder/widgets/shared/modal_dim.dart';
import 'package:chudder/widgets/shared/tv_dialog_frame.dart';

import 'harness/screen_app.dart';

const _sizes = [ScreenSize.phone, ScreenSize.desktop, ScreenSize.tv];

Future<void> _openDialog(ScreenRender r) async {
  final page = r.tester.element(find.byType(Scaffold).first);
  showTvDialog<void>(
    context: page,
    builder: (context) => Dialog(
      child: SizedBox(
        width: 300,
        height: 160,
        child: Center(
          child: TextButton(onPressed: () {}, child: const Text('A dialog')),
        ),
      ),
    ),
  );
  await r.settle();
  expect(find.text('A dialog'), findsOneWidget);
}

void _expectWholeWindowDim(ScreenRender r) {
  final window = Offset.zero & r.size.size;
  final barriers = r.tester.widgetList<ModalBarrier>(find.byType(ModalBarrier)).where((b) => (b.color?.a ?? 0) > 0);
  expect(barriers, isNotEmpty, reason: 'the dialog brings its own dim');
  final barrier = find.byWidget(barriers.last);
  expect(r.tester.getRect(barrier), window, reason: 'the dim covers the whole window');
  // The chrome above the pages is dimmed as far as the barrier is.
  expect(r.container.read(modalDimProvider).value, closeTo(ModalScrim.baseAlpha, 0.01));
  final rail = find.byKey(const Key('navigation_rail'));
  if (rail.evaluate().isNotEmpty) {
    expect(
      find.ancestor(of: rail, matching: find.byType(ModalDimmed)),
      findsOneWidget,
      reason: 'the side bar is dimmed',
    );
  }
}

void main() {
  renderScreen('dialog_home', sizes: _sizes, (r) async {
    await r.open('/dashboard');
    await _openDialog(r);
    await r.capture('dialog_home');
    _expectWholeWindowDim(r);
    if (r.size.isTv) {
      // The remote stays in the dialog.
      final focused = FocusManager.instance.primaryFocus?.context;
      expect(focused, isNotNull);
      expect(find.ancestor(of: find.byWidget(focused!.widget), matching: find.byType(Dialog)), findsWidgets);
    }
    if (r.size.isDesktop) {
      // Home draws its own title bar, inside the navigator and so under the
      // barrier. A press on its maximise button is still the button's, not
      // the barrier's.
      final maximise = find.descendant(of: find.byType(DefaultTitleBar).first, matching: find.byType(IconButton)).at(1);
      await r.tester.tapAt(r.tester.getCenter(maximise));
      await r.settle();
      expect(find.text('A dialog'), findsOneWidget, reason: 'the dialog stays open');
    }
    final rail = find.byKey(const Key('navigation_rail'));
    if (rail.evaluate().isNotEmpty && !r.size.isTv) {
      // A press on the dimmed side bar is a press beside the dialog: it closes it.
      await r.tester.tapAt(r.tester.getCenter(rail));
      await r.settle();
      expect(find.text('A dialog'), findsNothing);
      expect(r.container.read(modalDimProvider).value, 0);
    }
  });

  renderScreen('dialog_details', sizes: _sizes, (r) async {
    await r.open('/details?id=movie-0');
    await _openDialog(r);
    await r.capture('dialog_details');
    _expectWholeWindowDim(r);
    final titleBar = find.byType(DefaultTitleBar);
    if (r.size.isDesktop) {
      expect(titleBar, findsOneWidget);
      expect(find.ancestor(of: titleBar, matching: find.byType(ModalDimmed)), findsOneWidget);
      // Dimmed, still on top: a press on it reaches the title bar, not the
      // barrier, so the window's buttons work over a dialog.
      final box = r.tester.renderObject<RenderBox>(titleBar);
      final result = HitTestResult();
      WidgetsBinding.instance.hitTestInView(result, r.tester.getCenter(titleBar), r.tester.view.viewId);
      bool under(RenderObject target) {
        RenderObject? node = target;
        while (node != null) {
          if (node == box) return true;
          node = node.parent;
        }
        return false;
      }

      expect(result.path.any((entry) => entry.target is RenderObject && under(entry.target as RenderObject)), isTrue);

      // A press on the maximise button is the button's, not the barrier's.
      final maximise = find.descendant(of: titleBar, matching: find.byType(IconButton)).at(1);
      await r.tester.tap(maximise);
      await r.settle();
      expect(find.text('A dialog'), findsOneWidget, reason: 'the dialog stays open');
    }
  });
}
