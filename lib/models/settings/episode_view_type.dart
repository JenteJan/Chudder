import 'package:flutter/material.dart';

import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/util/localization_helper.dart';

/// The shape a show's episodes are in on its page. Remembered per kind of
/// device (see [ClientSettingsModel.episodeViewType]): a phone's list is no
/// answer for a television's row.
enum EpisodeDetailsViewType {
  /// The scrolling row the show page opens with.
  row(icon: IconsaxPlusBold.slider_horizontal),
  list(icon: IconsaxPlusBold.grid_6);

  const EpisodeDetailsViewType({required this.icon});

  String label(BuildContext context) => switch (this) {
    EpisodeDetailsViewType.row => context.localized.defaultLabel,
    EpisodeDetailsViewType.list => context.localized.list,
  };

  final IconData icon;
}
