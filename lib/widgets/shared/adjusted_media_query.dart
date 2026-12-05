import 'package:flutter/widgets.dart';

/// The surrounding [MediaQuery] with its padding changed for what is below.
///
/// Reading the whole MediaQuery to copy it ties whoever reads it to every
/// part of it, the keyboard's inset too: while the keyboard slides in or out
/// that inset changes every frame, and a page that copied the MediaQuery at
/// the top of its build - the library, with its whole grid - was built again
/// on every one of them. The keyboard's animation stuttered on a phone. Here
/// only this small widget reads it; the page asks for no more than it uses
/// ([MediaQuery.paddingOf] and the like).
class AdjustedMediaQuery extends StatelessWidget {
  const AdjustedMediaQuery({this.padding, this.viewPadding, required this.child, super.key});

  /// The new padding, from the one around it; unchanged when null.
  final EdgeInsets Function(EdgeInsets padding)? padding;

  /// The new view padding, from the one around it; unchanged when null.
  final EdgeInsets Function(EdgeInsets viewPadding)? viewPadding;

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    return MediaQuery(
      data: media.copyWith(
        padding: padding?.call(media.padding) ?? media.padding,
        viewPadding: viewPadding?.call(media.viewPadding) ?? media.viewPadding,
      ),
      child: child,
    );
  }
}
