import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:auto_route/auto_route.dart';

import 'package:chudder/widgets/shared/look_icon_button.dart';

extension RouterExtension on StackRouter {
  Future<bool> popBack() async {
    if (kIsWeb) {
      back();
      return canNavigateBack;
    } else {
      return maybePop();
    }
  }

  /// The way back, when there is one: the look's plain round button, named
  /// for a screen reader.
  Widget? backButton() {
    final VoidCallback? onTap = kIsWeb && canNavigateBack ? back : (canPop() ? () => maybePop() : null);
    if (onTap == null) return null;
    return Builder(
      builder: (context) => LookIconButton(
        tooltip: MaterialLocalizations.of(context).backButtonTooltip,
        onTap: onTap,
        icon: const BackButtonIcon(),
      ),
    );
  }
}
