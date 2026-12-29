import 'package:flutter/widgets.dart';

import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/labels/label_book.dart';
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

extension LabelRuleStatusText on LabelRuleStatus {
  String label(AppLocalizations l10n) => switch (this) {
    LabelRuleStatus.continuing => l10n.labelRuleContinuing,
    LabelRuleStatus.ended => l10n.labelRuleEnded,
  };
}

String? labelYears(AppLocalizations l10n, int? from, int? to) => switch ((from, to)) {
  (null, null) => null,
  (final from?, null) => l10n.labelRuleSince('$from'),
  (null, final to?) => l10n.labelRuleUntil('$to'),
  (final from?, final to?) => from == to ? '$from' : '$from–$to',
};

/// The things a rule can ask about, each changed on its own.
enum LabelRulePart {
  kind,
  status,
  watched,
  genres,
  score,
  critics,
  year,
  length,
  added,
  labels,
  other;

  String label(AppLocalizations l10n) => switch (this) {
    kind => l10n.labelRuleKind,
    status => l10n.labelRuleStatus,
    added => l10n.labelRuleAdded,
    labels => l10n.labelRuleLabels,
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
  /// What it asks of each thing it asks something about, the labels by what
  /// [nameOf] calls them.
  Map<LabelRulePart, List<String>> parts(AppLocalizations l10n, String? Function(String label) nameOf) => {
    LabelRulePart.kind: [
      if (series case final series?) (series ? FladderItemType.series : FladderItemType.movie).label(l10n, count: 2),
    ],
    LabelRulePart.status: [?status?.label(l10n)],
    LabelRulePart.genres: [...genres, ...notGenres.map(l10n.labelRuleNot)],
    LabelRulePart.watched: [?watched?.label(l10n), if (favourite) l10n.favorites],
    LabelRulePart.score: [if (score case final score?) '${scoreText(score)}+'],
    LabelRulePart.critics: [if (critics case final critics?) '${l10n.filterCriticsScore} ${scoreText(critics)}%+'],
    LabelRulePart.year: [for (final (from, to) in years) ?labelYears(l10n, from, to)],
    LabelRulePart.length: [
      if (minutes case final minutes?) l10n.labelRuleMinutes(minutes),
      if (longer case final longer?) l10n.labelRuleLonger(longer),
    ],
    LabelRulePart.added: [if (days case final days?) l10n.labelRuleDays(days)],
    LabelRulePart.labels: [
      for (final label in labels) nameOf(label) ?? l10n.labelRuleGone,
      for (final label in notLabels) l10n.labelRuleNot(nameOf(label) ?? l10n.labelRuleGone),
    ],
    LabelRulePart.other: [...studios, ...tags, ...ages, if (text.isNotEmpty) '‘$text’'],
  }..removeWhere((_, asked) => asked.isEmpty);

  /// What it asks, in a line.
  String describe(AppLocalizations l10n, String? Function(String label) nameOf) =>
      parts(l10n, nameOf).values.expand((asked) => asked).join(' · ');
}

extension LabelBookText on LabelBook {
  /// What the label [id] is called; null when it is not there any more.
  String? Function(String id) names(AppLocalizations l10n) =>
      (id) => label(id)?.titleIn(l10n);
}

/// Names to start from, with an icon each, for who would rather not type one.
List<(String name, String icon)> labelIdeas(BuildContext context) => [
  (context.localized.labelIdeaTogether, 'people'),
  (context.localized.labelIdeaAgain, 'lovely'),
  (context.localized.labelIdeaKids, 'game'),
  (context.localized.labelIdeaChristmas, 'tree'),
];
