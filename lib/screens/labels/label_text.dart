import 'package:flutter/widgets.dart';

import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/labels/label_rule.dart';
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

extension LabelRuleWatchedText on LabelRuleWatched {
  String label(AppLocalizations l10n) => switch (this) {
    LabelRuleWatched.unwatched => l10n.labelRuleUnwatched,
    LabelRuleWatched.started => l10n.labelRuleStarted,
    LabelRuleWatched.watched => l10n.labelRuleSeen,
  };
}

/// 7, and 7.5 where it is not whole.
String scoreText(double score) => score == score.roundToDouble() ? '${score.round()}' : '$score';

String? labelYears(AppLocalizations l10n, int? from, int? to) => switch ((from, to)) {
  (null, null) => null,
  (final from?, null) => l10n.labelRuleSince('$from'),
  (null, final to?) => l10n.labelRuleUntil('$to'),
  (final from?, final to?) => from == to ? '$from' : '$from–$to',
};

/// The things a rule can ask about, each changed on its own.
enum LabelRulePart {
  kind,
  watched,
  genres,
  score,
  critics,
  year,
  length,
  other;

  String label(AppLocalizations l10n) => switch (this) {
    kind => l10n.labelRuleKind,
    watched => l10n.labelRuleWatched,
    genres => l10n.genre(2),
    score => l10n.filterAudienceScore,
    critics => l10n.filterCriticsScore,
    year => l10n.labelRuleYear,
    length => l10n.labelRuleLength,
    other => l10n.labelRuleOther,
  };
}

extension LabelRuleText on LabelRule {
  /// What it asks of each thing it asks something about.
  Map<LabelRulePart, List<String>> parts(AppLocalizations l10n) => {
    LabelRulePart.kind: [
      if (series case final series?) (series ? FladderItemType.series : FladderItemType.movie).label(l10n, count: 2),
    ],
    LabelRulePart.genres: genres,
    LabelRulePart.watched: [?watched?.label(l10n), if (favourite) l10n.favorites],
    LabelRulePart.score: [if (score case final score?) '${scoreText(score)}+'],
    LabelRulePart.critics: [if (critics case final critics?) '${l10n.filterCriticsScore} ${scoreText(critics)}%+'],
    LabelRulePart.year: [?labelYears(l10n, from, to)],
    LabelRulePart.length: [if (minutes case final minutes?) l10n.labelRuleMinutes(minutes)],
    LabelRulePart.other: [...studios, ...tags, ...ages, if (text.isNotEmpty) '‘$text’'],
  }..removeWhere((_, asked) => asked.isEmpty);

  /// What it asks, in a line.
  String describe(AppLocalizations l10n) => parts(l10n).values.expand((asked) => asked).join(' · ');
}

/// Names to start from, with an icon each, for who would rather not type one.
List<(String name, String icon)> labelIdeas(BuildContext context) => [
  (context.localized.labelIdeaTogether, 'people'),
  (context.localized.labelIdeaAgain, 'lovely'),
  (context.localized.labelIdeaKids, 'game'),
  (context.localized.labelIdeaChristmas, 'tree'),
];
