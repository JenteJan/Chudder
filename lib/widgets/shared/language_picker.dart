import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/providers/watched_languages_provider.dart';
import 'package:chudder/screens/shared/outlined_text_field.dart';
import 'package:chudder/util/jellyfin_extension.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/subtitle_track_selection.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/look_choice_row.dart';
import 'package:chudder/widgets/shared/look_panel.dart';
import 'package:chudder/widgets/shared/look_section_label.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/widgets/shared/anchored_surface.dart';
import 'package:chudder/widgets/shared/empty_state.dart';

/// A language's everyday name: "Dutch" for "Dutch; Flemish", "Spanish"
/// for "Spanish; Castilian".
String cultureLabel(CultureDto culture) {
  final name = culture.displayName ?? culture.name ?? culture.threeLetterISOLanguageName ?? '';
  return name.split(RegExp(r'[;(]')).first.trim();
}

/// Languages people write subtitles in: the ones with a two-letter code.
/// The full ISO 639-2 list also carries Afrihili and Middle Dutch.
List<CultureDto> subtitleCultures(List<CultureDto> cultures) {
  final list =
      cultures
          .where(
            (c) => c.threeLetterISOLanguageName?.isNotEmpty == true && c.twoLetterISOLanguageName?.isNotEmpty == true,
          )
          .toList()
        ..sort((a, b) => cultureLabel(a).toLowerCase().compareTo(cultureLabel(b).toLowerCase()));
  return list;
}

/// The languages most likely to be picked from [cultures]: those of what has
/// been played here, most played first; then the account's own preferences
/// and the app's language, while that tally is still short.
List<CultureDto> likelyCultures(WidgetRef ref, List<CultureDto> cultures, Locale? locale, {int max = 6}) {
  final user = ref.read(userProvider)?.userConfiguration;
  final codes = [
    ...ref.read(watchedLanguagesProvider).likely(max: max),
    user?.audioLanguagePreference,
    user?.subtitleLanguagePreference,
    locale?.languageCode,
  ];
  final found = <CultureDto>[];
  for (final code in codes) {
    final culture = _cultureFor(cultures, code);
    if (culture != null && !found.contains(culture)) found.add(culture);
    if (found.length >= max) break;
  }
  return found;
}

CultureDto? _cultureFor(List<CultureDto> cultures, String? code) {
  final normalized = normalizeLanguage(code ?? '');
  if (normalized.isEmpty) return null;
  return cultures.firstWhereOrNull(
    (c) =>
        c.twoLetterISOLanguageName?.toLowerCase() == normalized ||
        normalizeLanguage(c.threeLetterISOLanguageName ?? '') == normalized,
  );
}

/// Asks for a language: every language worth subtitling in, searchable by
/// name or code, the likely ones on top. Resolves with the language's
/// three-letter code, an empty string for [offLabel] (subtitles off, any
/// language), or null when closed without a pick.
///
/// [selected] is the language chosen now (a code, or '' for [offLabel]): it
/// is marked, as every picker's choice is. [suggestions] go first among the
/// likely ones (the profile's subtitle language for a translation); [intro]
/// is a line over the search.
Future<String?> showLanguagePicker(
  BuildContext context, {
  required List<CultureDto> cultures,
  String? title,
  String? intro,
  String? selected,
  List<CultureDto> suggestions = const [],
  String? offLabel,
}) {
  return showAnchoredDialog<String>(
    context: context,
    width: 420,
    builder: (context) => LanguagePicker(
      cultures: cultures,
      title: title,
      intro: intro,
      selected: selected,
      suggestions: suggestions,
      offLabel: offLabel,
    ),
  );
}

/// The language picker [showLanguagePicker] opens: with the keyboard as well
/// as the pointer - type, Enter takes the top match, Down walks into the
/// list.
class LanguagePicker extends ConsumerStatefulWidget {
  const LanguagePicker({
    required this.cultures,
    this.title,
    this.intro,
    this.selected,
    this.suggestions = const [],
    this.offLabel,
    super.key,
  });

  final List<CultureDto> cultures;

  /// A first choice that is no language at all, answered with an empty
  /// string - subtitles off, say.
  final String? offLabel;

  /// Over the search field; "more languages" when not given.
  final String? title;
  final String? intro;

  /// The language chosen now, marked in the list; '' is [offLabel].
  final String? selected;
  final List<CultureDto> suggestions;

  @override
  ConsumerState<LanguagePicker> createState() => _LanguagePickerState();
}

/// What the picker's list holds: a heading, "off", or a language.
sealed class _PickerEntry {
  const _PickerEntry();
}

class _Heading extends _PickerEntry {
  const _Heading(this.text);
  final String text;
}

class _Off extends _PickerEntry {
  const _Off(this.label);
  final String label;
}

class _Language extends _PickerEntry {
  const _Language(this.culture);
  final CultureDto culture;
}

class _LanguagePickerState extends ConsumerState<LanguagePicker> {
  String _query = '';
  late final List<CultureDto> _all = subtitleCultures(widget.cultures);
  final FocusNode _firstResult = FocusNode();

  late final List<CultureDto> _likely = <CultureDto>{
    ...widget.suggestions.where(_all.contains),
    ...likelyCultures(ref, _all, Localizations.maybeLocaleOf(context)),
  }.toList();

  late final CultureDto? _selected = _cultureFor(_all, widget.selected);

  @override
  void dispose() {
    _firstResult.dispose();
    super.dispose();
  }

  List<CultureDto> get _matches {
    final query = _query.trim().toLowerCase();
    if (query.isEmpty) return _all;
    final starts = <CultureDto>[];
    final contains = <CultureDto>[];
    for (final c in _all) {
      final label = cultureLabel(c).toLowerCase();
      if (label.startsWith(query) || c.matchesLanguageCode(query)) {
        starts.add(c);
      } else if (label.contains(query)) {
        contains.add(c);
      }
    }
    // The likely ones first among what matches, too.
    final matches = [...starts, ...contains];
    return [...matches.where(_likely.contains), ...matches.whereNot(_likely.contains)];
  }

  List<_PickerEntry> _entries(List<CultureDto> list) => [
    if (widget.offLabel case final offLabel?) _Off(offLabel),
    if (_query.trim().isEmpty && _likely.isNotEmpty) ...[
      _Heading(context.localized.languagePickerLikely),
      for (final culture in _likely) _Language(culture),
      _Heading(context.localized.languagePickerAll),
    ],
    for (final culture in list) _Language(culture),
  ];

  void _pick(CultureDto culture) => Navigator.of(context).pop(culture.threeLetterISOLanguageName!.toLowerCase());

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final list = _matches;
    final entries = _entries(list);
    final first = entries.indexWhere((entry) => entry is! _Heading);
    final height = math.min(440.0, MediaQuery.sizeOf(context).height * 0.6);
    final look = ButtonLookData.of(context);
    // While something is typed, the row Enter takes (the top match) wears
    // the look's hover wash, so what Enter does is on screen.
    final enterTakes = _query.trim().isEmpty || list.isEmpty ? null : list.first;
    Widget marked(Widget row) => Stack(
      children: [
        Positioned.fill(
          child: Padding(
            padding: LookRowMetrics.inset,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: look.hoverWash,
                borderRadius: BorderRadius.circular(look.rowRadius),
              ),
            ),
          ),
        ),
        row,
      ],
    );
    return LookAlertDialog(
      title: Text(widget.title ?? context.localized.subtitleFinderMoreLanguages),
      contentPadding: const EdgeInsets.fromLTRB(8, 12, 8, 12),
      content: SizedBox(
        width: 400,
        height: height,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.intro case final intro?)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: Text(
                  intro,
                  style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
              ),
            Padding(
              padding: EdgeInsets.symmetric(horizontal: LookRowMetrics.inset.left),
              // The app's own field: down walks into the list from it on a
              // remote as well as at a keyboard, and select types with the
              // on-screen keyboard. Its edges are the rows' edges, its glyph
              // over their marks and its words over their names.
              child: CallbackShortcuts(
                bindings: {const SingleActivator(LogicalKeyboardKey.arrowDown): () => _firstResult.requestFocus()},
                child: OutlinedTextField(
                  autoFocus: true,
                  decoration: InputDecoration(
                    hintText: context.localized.search,
                    hintStyle: TextStyle(color: theme.colorScheme.onSurface.withValues(alpha: 0.5)),
                    prefixIcon: Align(
                      alignment: AlignmentDirectional.centerStart,
                      widthFactor: 1,
                      child: Icon(
                        Icons.search_rounded,
                        size: LookRowMetrics.iconSize,
                        color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
                      ),
                    ),
                    // The field's own inset (14) and this put the words where
                    // a row's title starts, past its mark and the gap.
                    // (A row's padding, mark and gap - 12 + 24 + 14 - less the
                    // field's inset of 14 and the 4 the field puts before its
                    // words itself.)
                    prefixIconConstraints: const BoxConstraints.tightFor(width: 32),
                  ),
                  onChanged: (value) => setState(() => _query = value),
                  onSubmitted: (_) {
                    if (list.isNotEmpty) _pick(list.first);
                  },
                ),
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: first < 0
                  ? noResultsState(context, query: _query, dense: true)
                  : ListView.builder(
                      itemCount: entries.length,
                      itemBuilder: (context, index) => switch (entries[index]) {
                        // Keyed, so a row keeps its own state as the filter
                        // moves the list under it.
                        _Heading(:final text) => LookSectionLabel(
                          text,
                          key: ValueKey('heading $text'),
                          padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
                        ),
                        _Off(:final label) => LookChoiceRow(
                          key: const ValueKey('off'),
                          title: label,
                          mark: LookChoiceMark.check,
                          selected: widget.selected == '',
                          autofocus: false,
                          focusNode: index == first ? _firstResult : null,
                          onTap: () => Navigator.of(context).pop(''),
                        ),
                        _Language(:final culture) => () {
                          final row = LookChoiceRow(
                            key: ValueKey('language ${culture.threeLetterISOLanguageName}'),
                            title: cultureLabel(culture),
                            mark: LookChoiceMark.check,
                            selected: culture == _selected,
                            autofocus: false,
                            trailing: Text(culture.threeLetterISOLanguageName!.toUpperCase()),
                            focusNode: index == first ? _firstResult : null,
                            onTap: () => _pick(culture),
                          );
                          return culture == enterTakes && culture != _selected ? marked(row) : row;
                        }(),
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: [
        LookButton(
          role: LookRole.plain,
          onTap: () => Navigator.of(context).pop(),
          child: Text(context.localized.cancel),
        ),
      ],
    );
  }
}
