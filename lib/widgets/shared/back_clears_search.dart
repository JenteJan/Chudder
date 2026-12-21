import 'package:flutter/material.dart';

import 'package:chudder/widgets/keyboard/on_screen_keyboard.dart';

/// Back with something typed in a search field empties the field first, and
/// leaves only from an empty one: a search typed in was its own step, and
/// back went straight past it off the page - on a remote the only way to
/// clear it was the keyboard's delete, a letter at a time.
///
/// [onClear] does what the field's own clear button does (the results, the
/// suggestions); the text is emptied here before it runs. A back while the
/// app's keyboard is open over the field only closes the keyboard.
class BackClearsSearch extends StatelessWidget {
  const BackClearsSearch({required this.controller, required this.onClear, required this.child, super.key});

  final TextEditingController controller;
  final VoidCallback onClear;
  final Widget child;

  /// Empties the search the selection is typing into, when it is one with
  /// something in it, and says whether it did.
  ///
  /// For a back that arrives as a key while the field has the selection: the
  /// field keeps it, and the same back from the empty field steps out of it.
  static bool clearFocused() {
    final search = FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<BackClearsSearch>();
    if (search == null || search.controller.text.isEmpty) return false;
    search._clear();
    return true;
  }

  void _clear() {
    controller.clear();
    onClear();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, child) => PopScope(
        canPop: controller.text.isEmpty,
        onPopInvokedWithResult: (didPop, _) {
          // This back closes the app's keyboard over the field; the search
          // stays for the results it shows.
          if (didPop || controller.text.isEmpty || keyboardOpenFor(controller)) return;
          _clear();
        },
        child: child!,
      ),
      child: child,
    );
  }
}
