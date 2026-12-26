import 'package:flutter/material.dart';

import 'package:chudder/theme/button_look.dart';
import 'package:chudder/widgets/shared/look_button.dart';

/// A secondary button's colours where it stands on a picture with nothing
/// behind it, no bar and no darkened edge: a poster, a scene.
///
/// Dark, with light words and edge: the see-through panes glass and spotlight
/// have for a button on the page all but vanished, words and all, on a light
/// picture. Classic's own fill is solid and stays.
({Color? fill, Color? content, Color? border}) onBarePicture(BuildContext context) =>
    ButtonLookData.of(context).look == ButtonLook.classic
    ? (fill: null, content: null, border: null)
    : (
        fill: Colors.black.withValues(alpha: 0.72),
        content: Colors.white,
        border: Colors.white.withValues(alpha: 0.45),
      );

/// [onBarePicture] for a main button: only glass's is see-through, the other
/// looks' accent is solid and reads on any picture.
({Color? fill, Color? content, Color? border}) mainOnBarePicture(BuildContext context) =>
    ButtonLookData.of(context).look == ButtonLook.glass
    ? onBarePicture(context)
    : (fill: null, content: null, border: null);

/// The arrow at the end of a row or a banner, over whatever picture is there.
class PictureArrowButton extends StatelessWidget {
  const PictureArrowButton({required this.icon, required this.onTap, super.key});

  static const double size = 44;

  final IconData icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = onBarePicture(context);
    return LookButton(
      role: LookRole.secondary,
      overMedia: true,
      width: size,
      height: size,
      padding: EdgeInsets.zero,
      radius: BorderRadius.circular(size / 2),
      fill: colors.fill,
      content: colors.content,
      border: colors.border,
      onTap: onTap,
      child: Icon(icon, size: 22),
    );
  }
}
