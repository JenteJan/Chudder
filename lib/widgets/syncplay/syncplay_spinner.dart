import 'package:flutter/material.dart';

import 'package:chudder/widgets/shared/look_spinner.dart';

/// SyncPlay's spinner: the app's [LookSpinner] at the small size it shows
/// beside one quiet word.
class SyncPlaySpinner extends StatelessWidget {
  const SyncPlaySpinner({this.size = 16, this.color, super.key});

  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) => LookSpinner(size: size, color: color);
}
