import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/providers/low_memory_provider.dart';
import 'package:chudder/widgets/navigation_scaffold/components/playback_chrome_actions.dart';

class _Memory extends LowMemoryNotifier {
  @override
  LowMemoryState build() => const LowMemoryState();

  void short(bool value) => state = LowMemoryState(active: value);
}

void main() {
  testWidgets('the blur of the buttons on a page goes while memory is short, and a button keeps its focus', (tester) async {
    final node = FocusNode();
    addTearDown(node.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [lowMemoryProvider.overrideWith(_Memory.new)],
        child: MaterialApp(
          home: BackdropGroup(
            child: ChromeFrost(
              child: TextButton(focusNode: node, onPressed: () {}, child: const Text('Back')),
            ),
          ),
        ),
      ),
    );
    node.requestFocus();
    await tester.pump();
    bool blurs() => tester.widget<BackdropFilter>(find.byType(BackdropFilter)).enabled;
    expect(blurs(), isTrue);

    final memory = ProviderScope.containerOf(tester.element(find.text('Back'))).read(lowMemoryProvider.notifier) as _Memory;
    memory.short(true);
    await tester.pump();
    expect(blurs(), isFalse);
    expect(node.hasFocus, isTrue);

    memory.short(false);
    await tester.pump();
    expect(blurs(), isTrue);
    expect(node.hasFocus, isTrue);
  });
}
