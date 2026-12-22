import 'package:flutter/material.dart';

import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/util/localization_helper.dart';

/// The shape a library's items are in. Remembered per kind of device, as the
/// episodes' is (see [ClientSettingsModel.libraryViewType]).
enum LibraryViewTypes {
  grid(icon: IconsaxPlusLinear.grid_2),
  list(icon: IconsaxPlusLinear.grid_6),
  masonry(icon: IconsaxPlusLinear.grid_3);

  const LibraryViewTypes({required this.icon});

  String label(BuildContext context) => switch (this) {
    LibraryViewTypes.grid => context.localized.grid,
    LibraryViewTypes.list => context.localized.list,
    LibraryViewTypes.masonry => context.localized.masonry,
  };

  final IconData icon;
}
