import 'dart:async';

import 'package:flutter/material.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/widgets/shared/search_field.dart';
import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/screens/settings/widgets/button_look_picker.dart';
import 'package:chudder/theme.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/focus_provider.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/settings/client_settings_page.dart';
import 'package:chudder/screens/settings/player_settings_page.dart';
import 'package:chudder/screens/settings/profile_settings_page.dart';
import 'package:chudder/screens/settings/settings_category.dart';
import 'package:chudder/screens/settings/settings_list_tile.dart';
import 'package:chudder/screens/settings/widgets/settings_label_divider.dart';
import 'package:chudder/screens/settings/widgets/settings_list_group.dart';
import 'package:chudder/screens/shared/animated_fade_size.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/item_actions.dart';
import 'package:chudder/widgets/shared/empty_state.dart';

/// The search field at the top of the Settings list.
///
/// The app's own field rather than a bare one: on a pad the selection rests
/// on the field as a whole, with the ring round it, select opens the
/// keyboard, and the arrows move on to the list and the bar instead of
/// walking a caret that has nowhere to go.
class SettingsSearchField extends StatelessWidget {
  final TextEditingController controller;
  final ValueChanged<String> onChanged;

  /// The titles to suggest for what has been typed, shown above the keys of
  /// the app's keyboard as they are in the library search.
  final FutureOr<List<String>> Function(String query)? suggestions;

  const SettingsSearchField({
    required this.controller,
    required this.onChanged,
    this.suggestions,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      child: SearchField(
        controller: controller,
        onChanged: onChanged,
        onSubmitted: onChanged,
        onCleared: () => onChanged(''),
        hint: context.localized.search,
        searchQuery: suggestions,
        contentPadding: const EdgeInsets.symmetric(vertical: 12),
      ),
    );
  }
}

/// A settings row that matched the query, kept together with the page and
/// section it lives on so the result can be labelled and jumped to.
class SettingsSearchHit {
  final String page;
  final String? section;
  final PageRouteInfo route;
  final Widget widget;
  final int score;

  /// The row's title, as its label reads.
  final String title;

  const SettingsSearchHit({
    required this.page,
    required this.section,
    required this.route,
    required this.widget,
    required this.score,
    required this.title,
  });

  String get breadcrumb => section == null ? page : "$page  ›  $section";
}

/// Search results ready to drop into a [SettingsScaffold]'s `items`.
///
/// The rows are the real setting widgets rather than links to them, so a
/// setting can be changed straight from the results without opening its page.
/// Every group is headed by a breadcrumb that opens the owning page.
List<Widget> buildSettingsSearchResults(
  BuildContext context,
  WidgetRef ref,
  String query, {
  required Function setState,
  required void Function(PageRouteInfo route) onNavigate,
}) {
  final hits = searchSettings(
    context,
    ref,
    query,
    setState: setState,
  );

  if (hits.isEmpty) return [noResultsState(context, query: query)];

  // Group in score order so the strongest match decides where its group lands.
  final groups = <String, List<SettingsSearchHit>>{};
  for (final hit in hits) {
    groups.putIfAbsent(hit.breadcrumb, () => []).add(hit);
  }

  return [
    for (final group in groups.entries) ...[
      _BreadcrumbHeader(
        label: group.key,
        onTap: () => onNavigate(group.value.first.route),
      ),
      ...group.value.indexed.map(
        (entry) => _asGroupChild(entry.$2.widget, isLast: entry.$1 == group.value.length - 1),
      ),
      const SizedBox(height: 12),
    ],
  ];
}

/// Builds every settings page's rows and returns those matching [query],
/// best match first.
///
/// The pages are built but never mounted here, so this walks plain widget
/// objects to read their labels - a page whose rows can't be built (missing
/// user data, for instance) is skipped rather than breaking the search.
List<SettingsSearchHit> searchSettings(
  BuildContext context,
  WidgetRef ref,
  String query, {
  required Function setState,
  int limit = 50,
}) {
  final tokens = _tokenize(query);
  if (tokens.isEmpty) return const [];

  // English always works besides the app's own language: the rows are read
  // a second time in English, and a row is found by either.
  final english = Localizations.localeOf(context).languageCode == 'en'
      ? null
      : lookupAppLocalizations(const Locale('en'));

  final hits = <SettingsSearchHit>[];

  for (final source in _sources(context, ref, setState)) {
    final List<_SearchSection> sections;
    try {
      sections = source.sections();
    } catch (_) {
      continue;
    }
    var inEnglish = const <_SearchSection>[];
    if (english != null) {
      try {
        inEnglish = readInLanguage(english, source.sections);
      } catch (_) {
        // Found in the app's own language only.
      }
    }
    final page = source.title(context.localized);
    final englishPage = english == null ? null : source.title(english);

    for (final (at, section) in sections.indexed) {
      // Rows are matched by place: a section that came out differently is
      // read in one language only rather than mixing rows up.
      final englishSection = inEnglish.length == sections.length && inEnglish[at].items.length == section.items.length
          ? inEnglish[at]
          : null;
      // The heading over a row, inside the section that has a title already.
      String? heading;
      String? englishHeading;
      for (final (index, item) in section.items.indexed) {
        final englishItem = englishSection?.items[index];
        final title = _sectionTitleOf(item);
        if (title != null) {
          heading = title;
          englishHeading = englishItem == null ? null : _sectionTitleOf(englishItem);
          continue;
        }

        final texts = <String>[];
        final englishTexts = <String>[];
        try {
          _collectText(context, item, texts);
          if (englishItem != null) readInLanguage(english!, () => _collectText(context, englishItem, englishTexts));
        } catch (_) {
          if (texts.isEmpty) continue;
        }
        if (texts.isEmpty) continue;

        final own = [page, ?section.title, ?heading];
        final inOther = [?englishPage, ?englishSection?.title, ?englishHeading];
        var score = _matchScore(tokens, texts.first, [...texts.skip(1), ...own, ...englishTexts, ...inOther].join(" "));
        if (englishTexts.isNotEmpty) {
          // The English title counts as a title.
          final asEnglish = _matchScore(
            tokens,
            englishTexts.first,
            [...englishTexts.skip(1), ...inOther, ...texts, ...own].join(" "),
          );
          if (asEnglish != null && (score == null || asEnglish > score)) score = asEnglish;
        }
        if (score == null) continue;

        hits.add(SettingsSearchHit(
          page: page,
          section: section.title ?? heading,
          route: section.route,
          widget: item,
          score: score,
          title: texts.first,
        ));
      }
    }
  }

  hits.sort((a, b) => b.score.compareTo(a.score));
  return hits.length > limit ? hits.sublist(0, limit) : hits;
}

/// Rows found together: those of one category, with the page that shows them.
/// Without a [title] of its own its rows' headings name where they are.
typedef _SearchSection = ({String? title, PageRouteInfo route, List<Widget> items});

typedef _SearchSource = ({
  String Function(AppLocalizations l10n) title,
  List<_SearchSection> Function() sections,
});

/// Every settings page. What a page's list opens elsewhere in the app (the
/// labels) is found as the entry in that list.
List<_SearchSource> _sources(BuildContext context, WidgetRef ref, Function setState) {
  List<_SearchSection> sectionsOf(List<SettingsCategory> categories, PageRouteInfo Function(String? id) routeOf) => [
        for (final category in categories)
          category.onOpen == null
              ? (title: category.title, route: routeOf(category.id), items: category.items)
              : (
                  title: null,
                  route: routeOf(null),
                  items: [SettingsCategoryTile(category: category, onTap: category.onOpen!)],
                ),
      ];
  return [
    (
      title: (l10n) => l10n.settingsClientTitle,
      sections: () => sectionsOf(
            buildClientSettingsCategories(context, ref, setState: setState),
            (id) => ClientSettingsRoute(category: id),
          ),
    ),
    (
      title: (l10n) => l10n.settingsPlayerTitle,
      sections: () => sectionsOf(
            buildPlayerSettingsCategories(context, ref),
            (id) => PlayerSettingsRoute(category: id),
          ),
    ),
    (
      title: (l10n) => l10n.settingsProfileTitle,
      sections: () => [
            (title: null, route: const ProfileSettingsRoute(), items: buildProfileSettingsItems(context, ref)),
          ],
    ),
  ];
}

/// Setting titles to suggest for [query], best match first and each once.
List<String> settingsSuggestions(List<SettingsSearchHit> hits, {int limit = 5}) =>
    hits.map((hit) => hit.title).toSet().take(limit).toList();

/// Re-wraps a matched row so the rounded group styling still reads correctly
/// once the row sits in a results group instead of its own page.
Widget _asGroupChild(Widget widget, {required bool isLast}) {
  if (widget is SettingsListChild) {
    return SettingsListChild(isLast: isLast, child: widget.child);
  }
  return SettingsListChild(isLast: isLast, child: widget);
}

class _BreadcrumbHeader extends StatelessWidget {
  final String label;
  final VoidCallback onTap;

  const _BreadcrumbHeader({required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return SettingsListGroupTitle(
      label: FocusButton(
        borderRadius: FladderTheme.smallShape.borderRadius,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                ),
              ),
              Icon(
                IconsaxPlusLinear.arrow_right_3,
                size: 18,
                color: Theme.of(context).colorScheme.primary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// --- Matching ---

List<String> _tokenize(String query) =>
    query.toLowerCase().split(RegExp(r'\s+')).where((token) => token.isNotEmpty).toList();

/// Score for [query] against a row, or null when any of its words matches
/// neither the title nor the surrounding text. Title matches count triple so
/// "video" ranks the row actually called "Video" above rows that merely
/// mention it.
int? settingsMatchScore(String query, String title, String details) => _matchScore(_tokenize(query), title, details);

int? _matchScore(List<String> tokens, String title, String details) {
  if (tokens.isEmpty) return null;
  final lowerTitle = title.toLowerCase();
  final lowerDetails = details.toLowerCase();

  var total = 0;
  for (final token in tokens) {
    final inTitle = _tokenScore(token, lowerTitle);
    final inDetails = _tokenScore(token, lowerDetails);
    if (inTitle == null && inDetails == null) return null;
    total += (inTitle ?? 0) * 3 + (inDetails ?? 0);
  }
  return total;
}

/// Scores one token against one string: a straight substring hit beats a
/// fuzzy one, and a hit at the start of a word beats one mid-word.
int? _tokenScore(String token, String text) {
  if (text.isEmpty) return null;

  final index = text.indexOf(token);
  if (index >= 0) {
    var score = 1000 - index.clamp(0, 900);
    if (_startsWord(text, index)) score += 500;
    return score;
  }
  return _subsequenceScore(token, text);
}

/// Fuzzy fallback: every character of the token has to appear in order.
/// Characters that land next to each other, or at the start of a word, score
/// higher, so "vidscal" prefers "Video scaling" over an incidental match.
int? _subsequenceScore(String token, String text) {
  var cursor = 0;
  var score = 0;
  var streak = 0;

  for (var i = 0; i < token.length; i++) {
    final found = text.indexOf(token[i], cursor);
    if (found < 0) return null;
    streak = (i > 0 && found == cursor) ? streak + 1 : 0;
    score += 10 + streak * 5;
    if (_startsWord(text, found)) score += 15;
    cursor = found + 1;
  }
  return score;
}

bool _startsWord(String text, int index) {
  if (index == 0) return true;
  final previous = text[index - 1];
  return !RegExp(r'[a-z0-9]').hasMatch(previous);
}

// --- Widget introspection ---

/// The section heading a settings item declares, if it is one.
String? _sectionTitleOf(Widget widget) {
  if (widget is SettingsLabelDivider) return widget.label;
  if (widget is SettingsListGroupTitle) {
    final label = widget.label;
    if (label is SettingsLabelDivider) return label.label;
  }
  return null;
}

/// The readable text of a settings row, title first.
List<String> settingsRowText(BuildContext context, Widget widget) {
  final out = <String>[];
  _collectText(context, widget, out);
  return out;
}

/// Collects the readable text of a settings row, title first.
///
/// Only the wrappers the settings pages actually use are unpacked; anything
/// else contributes nothing rather than guessing.
void _collectText(BuildContext context, Widget? widget, List<String> out, {int depth = 0}) {
  if (widget == null || depth > 8 || out.length > 60) return;

  void recurse(Widget? child) => _collectText(context, child, out, depth: depth + 1);

  switch (widget) {
    case Text text:
      final value = text.data ?? text.textSpan?.toPlainText();
      if (value != null && value.trim().isNotEmpty) out.add(value.trim());
    case SettingsLabelDivider divider:
      out.add(divider.label);
    case SettingsListTile tile:
      recurse(tile.label);
      recurse(tile.subLabel);
      out.addAll(tile.searchValues);
    case SettingsCategoryTile tile:
      out.add(tile.category.title);
    case SettingsListTileCheckbox tile:
      recurse(tile.label);
      recurse(tile.subLabel);
    case SettingsListTileEnum tile:
      recurse(tile.label);
      recurse(tile.subLabel);
      if (tile.current != null) out.add(tile.current!);
      // Every choice it offers, not only the one it is on.
      try {
        for (final action in tile.itemBuilder(context)) {
          if (action is ItemActionButton) recurse(action.label);
        }
      } catch (_) {
        // Choices that need a mounted element.
      }
    case ButtonLookPicker _:
      // Cards rather than a row: indexed by what they are called, so
      // "button", "glass" or "spotlight" finds them.
      out.add(context.localized.buttonLook);
      out.add(context.localized.buttonLookDesc);
      for (final look in ButtonLook.values) {
        out.add(look.label(context));
      }
    case SettingsWithDependents setting:
      // Found by its dependents' words too, folded away or not: "crossfade
      // duration" finds the crossfade, which shows the duration once on.
      recurse(setting.parent);
      setting.dependents.forEach(recurse);
    case SettingsListChild child:
      recurse(child.child);
    case SettingsListGroupTitle title:
      recurse(title.label);
    case ExpansionTile tile:
      recurse(tile.title);
      tile.children.forEach(recurse);
    case AnimatedFadeSize animated:
      recurse(animated.child);
    case Builder builder:
      // Some rows are built lazily; the builders only read localization and
      // theme off the context, so running one here is safe.
      try {
        recurse(builder.builder(context));
      } catch (_) {
        // Skip rows that need a mounted element.
      }
    case Card card:
      recurse(card.child);
    case Container container:
      recurse(container.child);
    case Material material:
      recurse(material.child);
    case InkWell inkWell:
      recurse(inkWell.child);
    case ProxyWidget proxy:
      recurse(proxy.child);
    case SingleChildRenderObjectWidget single:
      recurse(single.child);
    case MultiChildRenderObjectWidget multi:
      multi.children.forEach(recurse);
    default:
      return;
  }
}
