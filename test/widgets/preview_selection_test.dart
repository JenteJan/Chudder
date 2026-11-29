import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/util/key_steering.dart';
import 'package:chudder/widgets/shared/card_preview.dart';

void main() {
  tearDown(() => FocusManager.instance.highlightStrategy = FocusHighlightStrategy.automatic);

  // Back to a touch, which ends any steering by keys.
  Future<void> touch(WidgetTester tester) async {
    FocusManager.instance.highlightStrategy = FocusHighlightStrategy.automatic;
    await tester.tapAt(Offset.zero);
  }

  testWidgets('focus moved by the arrows selects a card for a keyboard or remote', (tester) async {
    await tester.pumpWidget(const SizedBox());
    await touch(tester);
    final selection = PreviewSelection()..focused = true;
    expect(selection.active.value, isFalse);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    expect(selection.active.value, isTrue);
    selection.dispose();
  });

  testWidgets('a volume or media key on a phone selects nothing', (tester) async {
    await tester.pumpWidget(const SizedBox());
    await touch(tester);
    final selection = PreviewSelection()..focused = true;
    await tester.sendKeyEvent(LogicalKeyboardKey.audioVolumeUp);
    await tester.sendKeyEvent(LogicalKeyboardKey.mediaPlayPause);
    expect(FocusManager.instance.highlightMode, FocusHighlightMode.traditional, reason: 'Flutter takes them for keys');
    expect(selection.active.value, isFalse);
    selection.dispose();
  });

  testWidgets('a volume key while steering keeps the selection, and a button agrees with the card', (tester) async {
    await tester.pumpWidget(const SizedBox());
    await touch(tester);
    final selection = PreviewSelection()..focused = true;
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.audioVolumeDown);
    expect(selection.active.value, isTrue);
    expect(KeySteering.active, isTrue, reason: 'one rule for cards and buttons');
    await touch(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.audioVolumeDown);
    expect(selection.active.value, isFalse);
    expect(KeySteering.active, isFalse);
    selection.dispose();
  });

  testWidgets('focus handed back on a touch screen selects nothing', (tester) async {
    await tester.pumpWidget(const SizedBox());
    await touch(tester);
    FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTouch;
    final selection = PreviewSelection()..focused = true;
    expect(selection.active.value, isFalse);
    selection.dispose();
  });

  testWidgets('a touch drops the selection a remote had made', (tester) async {
    await tester.pumpWidget(const SizedBox());
    final selection = PreviewSelection()..focused = true;
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    expect(selection.active.value, isTrue);
    await touch(tester);
    expect(selection.active.value, isFalse);
    selection.dispose();
  });

  testWidgets('hover selects whatever the focus mode', (tester) async {
    await tester.pumpWidget(const SizedBox());
    FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTouch;
    final selection = PreviewSelection()..hovered = true;
    expect(selection.active.value, isTrue);
    selection.dispose();
  });
}
