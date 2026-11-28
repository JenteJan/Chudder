import 'dart:async';

import 'package:flutter/material.dart';

import 'package:chudder/screens/shared/chudder_icon.dart';
import 'package:chudder/screens/shared/look_style.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/look_button.dart';

/// The main action on an album or artist page: the look's primary button with
/// the play glyph and its word, at the action row's height.
///
/// It used to be an icon-only square the size of the favourite beside it, and
/// in classic the two were the same pink - the page's main action read as a
/// twin of the heart. This is the same primary every video page leads with.
class MusicPlayButton extends StatelessWidget {
  const MusicPlayButton({required this.onTap, this.autofocus = false, super.key});

  /// Null shows it dimmed, with nothing to play yet.
  final FutureOr<void> Function()? onTap;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final onTap = this.onTap;
    return LookButton(
      role: LookRole.primary,
      autofocus: autofocus,
      height: lookActionHeight,
      padding: const EdgeInsets.symmetric(horizontal: 20),
      icon: const ChudderPlayIcon(),
      onTap: onTap == null ? null : () => onTap(),
      // No scroll of its own on focus: it is the page's opening focus on a
      // remote, and pulling itself to the remote's rest line took the hero
      // off the top of the page before anyone had pressed anything. A move
      // onto it by the remote still scrolls it into view.
      child: Text(context.localized.playLabel),
    );
  }
}
