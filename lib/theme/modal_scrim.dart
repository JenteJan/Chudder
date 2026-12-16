import 'package:flutter/material.dart';

/// The dim laid over the page behind whatever modal is open: one family, so
/// every dialog, sheet and side sheet steps the page back the same way.
///
/// Set once in the theme ([DialogThemeData.barrierColor],
/// [BottomSheetThemeData.modalBarrierColor]), so a plain [showDialog] or
/// [showModalBottomSheet] gets [base] without asking; the routes the app
/// builds by hand take it from here. [ModalDim] follows whatever alpha the
/// route ends up with, so the chrome above the pages dims along.
abstract final class ModalScrim {
  /// How dark the page stands behind a dialog or sheet: material_ui 1.12's
  /// default. Flutter material's black54 read as the page being switched off.
  static const double baseAlpha = 0.32;

  /// A dialog opened over another dialog: as dark as two [base] barriers
  /// stacked, so the dialog underneath steps back a clear step instead of
  /// reading round the new one's edges.
  static const double nestedAlpha = 1 - (1 - baseAlpha) * (1 - baseAlpha);

  /// A panel over the playing film: darker than [base], as the picture is
  /// brighter and busier than any page and the panel has to stand out of it.
  static const double overVideoAlpha = 0.45;

  /// A panel over the film that shows its own effect on the picture (the
  /// subtitle style controls): barely there, so the subtitle can be judged.
  static const double seeThroughAlpha = 0.1;

  static Color _scrim(BuildContext context, double alpha) =>
      Theme.of(context).colorScheme.scrim.withValues(alpha: alpha);

  /// The colour for [baseAlpha] in [scheme], for the theme itself.
  static Color baseOf(ColorScheme scheme) => scheme.scrim.withValues(alpha: baseAlpha);

  static Color base(BuildContext context) => _scrim(context, baseAlpha);

  static Color nested(BuildContext context) => _scrim(context, nestedAlpha);

  static Color overVideo(BuildContext context) => _scrim(context, overVideoAlpha);

  static Color seeThrough(BuildContext context) => _scrim(context, seeThroughAlpha);
}
