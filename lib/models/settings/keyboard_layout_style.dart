import 'package:flutter/widgets.dart';

import 'package:chudder/util/localization_helper.dart';

/// The order of the letters on the app's on-screen keyboard.
enum KeyboardLayoutStyle {
  /// a to z, read like a book: the quickest to find a letter with a remote.
  alphabetical,

  /// The rows of a typewriter, for whoever knows where the keys are.
  qwerty;

  String label(BuildContext context) => switch (this) {
    KeyboardLayoutStyle.alphabetical => context.localized.keyboardLayoutAlphabetical,
    KeyboardLayoutStyle.qwerty => context.localized.keyboardLayoutQwerty,
  };
}
