import 'package:flutter/material.dart';

import 'package:chudder/theme/button_look.dart';
import 'package:chudder/widgets/shared/look_button.dart';

/// An icon on its own as a button - refresh, add, close, a toolbar's tools -
/// drawn as the look's [role] (plain by default, secondary for the tonal
/// ones), [size] square, with the look's focus mark. The [IconButton] of the
/// button looks.
class LookIconButton extends StatelessWidget {
  const LookIconButton({
    required this.icon,
    required this.onTap,
    this.tooltip,
    this.role = LookRole.plain,
    this.size = 40,
    this.iconSize = 20,
    this.selected = false,
    this.autofocus = false,
    this.focusNode,
    this.content,
    this.overMedia = false,
    super.key,
  });

  final Widget icon;

  /// Null shows it dimmed, with nothing to do.
  final VoidCallback? onTap;
  final String? tooltip;
  final LookRole role;
  final double size;
  final double iconSize;
  final bool selected;
  final bool autofocus;
  final FocusNode? focusNode;

  /// A colour of the caller's own for the icon (a warning's red).
  final Color? content;
  final bool overMedia;

  @override
  Widget build(BuildContext context) {
    return LookButton(
      role: role,
      width: size,
      height: size,
      padding: EdgeInsets.zero,
      radius: BorderRadius.circular(size),
      selected: selected,
      autofocus: autofocus,
      focusNode: focusNode,
      tooltip: tooltip,
      content: content,
      overMedia: overMedia,
      onTap: onTap,
      child: IconTheme.merge(
        data: IconThemeData(size: iconSize),
        child: icon,
      ),
    );
  }
}

/// The one close (x) of the app's panels - a sheet's header, a dialog's
/// title line, the player's side panels: the look's plain icon button, 40
/// square and round, nothing at rest and the look's own focus mark (ring,
/// glow, lit) when the remote lands on it. Closes what it sits in unless
/// [onTap] says otherwise.
class LookCloseButton extends StatefulWidget {
  const LookCloseButton({this.onTap, this.icon, this.autofocus = false, this.focusNode, super.key});

  /// Its size, the same as a dialog's buttons are tall.
  static const double size = 40;

  /// The app's one cross: a panel's close, the player's stop, a chip's
  /// remove, a field's clear. The focus mark gives it its shape; a circled
  /// or boxed cross inside a round mark read as two rings.
  static const IconData glyph = Icons.close_rounded;

  final VoidCallback? onTap;
  final Widget? icon;
  final bool autofocus;
  final FocusNode? focusNode;

  static final Expando<bool> _closes = Expando();

  /// Whether [node] is a close's: what opens with the remote's selection
  /// starts on its first entry, not on the close in the corner that reading
  /// order puts first.
  static bool isClose(FocusNode? node) => node != null && _closes[node] == true;

  @override
  State<LookCloseButton> createState() => _LookCloseButtonState();
}

class _LookCloseButtonState extends State<LookCloseButton> {
  FocusNode? _own;

  FocusNode get _node => widget.focusNode ?? (_own ??= FocusNode());

  @override
  void dispose() {
    _own?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final node = _node;
    LookCloseButton._closes[node] = true;
    return LookIconButton(
      size: LookCloseButton.size,
      iconSize: 22,
      autofocus: widget.autofocus,
      focusNode: node,
      tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
      onTap: widget.onTap ?? () => Navigator.of(context).maybePop(),
      icon: widget.icon ?? const Icon(LookCloseButton.glyph),
    );
  }
}

/// The back arrow of a page or a side sheet's header: [LookCloseButton]'s
/// size and look, the platform's back arrow, going back unless [onTap] says
/// otherwise. The [BackButton] of the button looks.
class LookBackButton extends StatelessWidget {
  const LookBackButton({this.onTap, super.key});

  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return LookIconButton(
      size: LookCloseButton.size,
      iconSize: 22,
      tooltip: MaterialLocalizations.of(context).backButtonTooltip,
      onTap: onTap ?? () => Navigator.of(context).maybePop(),
      icon: const BackButtonIcon(),
    );
  }
}
