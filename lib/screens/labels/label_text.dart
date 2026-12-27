import 'package:flutter/widgets.dart';

import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/models/labels/media_label.dart';
import 'package:chudder/util/localization_helper.dart';

extension MediaLabelText on MediaLabel {
  /// What it is called: Watch later in the app's language until it is given a
  /// name.
  String title(BuildContext context) => titleIn(context.localized);

  String titleIn(AppLocalizations l10n) => name ?? l10n.labelWatchLater;
}

extension LabelSortText on LabelSort {
  String label(BuildContext context) => switch (this) {
    LabelSort.added => context.localized.labelSortAdded,
    LabelSort.name => context.localized.sortName,
    LabelSort.newest => context.localized.labelSortNewest,
    LabelSort.shortest => context.localized.labelSortShortest,
    LabelSort.rating => context.localized.labelSortRating,
    LabelSort.daily => context.localized.labelSortDaily,
  };
}

/// Names to start from, with an icon each, for who would rather not type one.
List<(String name, String icon)> labelIdeas(BuildContext context) => [
  (context.localized.labelIdeaTogether, 'people'),
  (context.localized.labelIdeaAgain, 'lovely'),
  (context.localized.labelIdeaKids, 'game'),
  (context.localized.labelIdeaChristmas, 'tree'),
];
