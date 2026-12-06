import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/models/items/images_models.dart';
import 'package:chudder/models/local_media/local_media_entry.dart';
import 'package:chudder/models/local_media/local_media_matcher.dart';
import 'package:chudder/models/local_media/local_media_name_parser.dart';
import 'package:chudder/providers/local_media_provider.dart';
import 'package:chudder/screens/shared/default_alert_dialog.dart';
import 'package:chudder/screens/shared/outlined_text_field.dart';
import 'package:chudder/theme.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/fladder_image.dart';
import 'package:chudder/util/focus_provider.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/look_choice_chips.dart';
import 'package:chudder/widgets/shared/look_panel.dart';
import 'package:chudder/widgets/shared/look_spinner.dart';
import 'package:chudder/widgets/shared/safe_html.dart';
import 'package:chudder/widgets/shared/tv_dialog_frame.dart';

/// Lets the user say what a local file is: a search of the library (and the
/// server's metadata providers), a film or an episode, or nothing but its
/// own name. The choice is kept and not matched over again.
Future<void> showLocalMatchDialog(BuildContext context, LocalMediaEntry entry) => showTvDialog<void>(
      context: context,
      builder: (_) => LocalMatchDialog(entry: entry),
    );

class LocalMatchDialog extends ConsumerStatefulWidget {
  const LocalMatchDialog({required this.entry, super.key});

  final LocalMediaEntry entry;

  @override
  ConsumerState<LocalMatchDialog> createState() => _LocalMatchDialogState();
}

class _LocalMatchDialogState extends ConsumerState<LocalMatchDialog> {
  late final ParsedMediaName parsed = widget.entry.parsed;
  late final TextEditingController query = TextEditingController(text: parsed.title);
  late final TextEditingController season = TextEditingController(text: '${parsed.season ?? 1}');
  late final TextEditingController episode = TextEditingController(text: '${parsed.episode ?? 1}');
  late bool series = parsed.isEpisode;

  List<LocalMatchCandidate>? results;
  bool searching = false;
  bool applying = false;
  int _search = 0;

  /// The best result: a remote moves onto it when results come in, as the
  /// search button had the focus while they were looked up.
  final FocusNode _firstResult = FocusNode(debugLabel: 'first match');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _runSearch());
  }

  @override
  void dispose() {
    query.dispose();
    season.dispose();
    episode.dispose();
    _firstResult.dispose();
    super.dispose();
  }

  LocalMediaMatcher get _matcher => LocalMediaMatcher(ref.read(localMatchApiProvider));

  Future<void> _runSearch() async {
    final text = query.text.trim();
    if (text.isEmpty) return;
    final search = ++_search;
    setState(() => searching = true);
    final found = await _matcher.candidates(text, year: series ? null : parsed.year, series: series);
    if (!mounted || search != _search) return;
    setState(() {
      results = found;
      searching = false;
    });
    if (found.isNotEmpty && AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _firstResult.requestFocus();
      });
    }
  }

  Future<void> _pick(LocalMatchCandidate candidate) async {
    if (applying) return;
    setState(() => applying = true);
    final numbers = ParsedMediaName(
      title: candidate.name,
      year: candidate.year,
      season: series ? int.tryParse(season.text.trim()) : null,
      episode: series ? int.tryParse(episode.text.trim()) : null,
      episodeTitle: parsed.episodeTitle,
    );
    final match = await _matcher.resolve(candidate, numbers, pinned: true);
    if (!mounted) return;
    ref.read(localMediaProvider.notifier).setMatch(widget.entry.id, match);
    Navigator.of(context).pop();
  }

  void _useFileName() {
    ref.read(localMediaProvider.notifier).setMatch(widget.entry.id, const LocalMediaMatch.none());
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final localized = context.localized;
    final theme = Theme.of(context);
    final dPad = AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad;
    final found = results;

    return LookAlertDialog(
      title: Text(localized.localFilesFindMatch),
      contentScrolls: true,
      constraints: const BoxConstraints(minWidth: 280, maxWidth: 640),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          Text(
            widget.entry.fileName,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
          LookChoiceChips<bool>(
            options: {false: localized.localFilesKindFilm, true: localized.localFilesKindShow},
            selected: series,
            onSelected: (value) {
              setState(() => series = value);
              _runSearch();
            },
          ),
          Row(
            spacing: 8,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: OutlinedTextField(
                  controller: query,
                  label: localized.localFilesSearchLabel,
                  textInputAction: TextInputAction.search,
                  onSubmitted: (_) => _runSearch(),
                ),
              ),
              if (series) ...[
                SizedBox(
                  width: 96,
                  child: OutlinedTextField(
                    controller: season,
                    label: localized.localFilesSeasonLabel,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  ),
                ),
                SizedBox(
                  width: 96,
                  child: OutlinedTextField(
                    controller: episode,
                    label: localized.localFilesEpisodeLabel,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  ),
                ),
              ],
              LookButton(
                role: LookRole.secondary,
                // Nothing to pick yet: a remote starts on the search.
                autofocus: dPad && (found == null || found.isEmpty),
                icon: const Icon(IconsaxPlusLinear.search_normal_1),
                onTap: searching ? null : _runSearch,
                child: Text(localized.search),
              ),
            ],
          ),
          if (searching || applying)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Center(child: SizedBox.square(dimension: 28, child: LookSpinner())),
            )
          else if (found != null && found.isEmpty)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(localized.noResults, textAlign: TextAlign.center),
            )
          else if (found != null)
            for (final (index, candidate) in found.indexed)
              _CandidateRow(
                candidate: candidate,
                focusNode: index == 0 ? _firstResult : null,
                onTap: () => _pick(candidate),
              ),
        ],
      ),
      actions: [
        LookDialogAction.secondary(label: localized.localFilesUseFileName, onTap: _useFileName),
        LookDialogAction.cancel(label: localized.cancel, onTap: () => Navigator.of(context).pop()),
      ],
    );
  }
}

class _CandidateRow extends StatelessWidget {
  const _CandidateRow({required this.candidate, required this.onTap, this.focusNode});

  final LocalMatchCandidate candidate;
  final FocusNode? focusNode;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final localized = context.localized;
    final image = candidate.imageUrl;
    final source = switch (candidate.source) {
      LocalMatchSource.library => localized.localFilesInLibrary,
      _ => candidate.providerName != null
          ? localized.localFilesFromProvider(candidate.providerName!)
          : localized.localFilesLookedUp,
    };
    return FocusButton(
      focusNode: focusNode,
      onTap: onTap,
      borderRadius: FladderTheme.smallShape.borderRadius,
      child: Padding(
        padding: const EdgeInsets.all(6),
        child: SizedBox(
          height: 84,
          child: Row(
            spacing: 12,
            children: [
              AspectRatio(
                aspectRatio: 2 / 3,
                child: ClipRRect(
                  borderRadius: FladderTheme.smallShape.borderRadius,
                  child: image == null
                      ? ColoredBox(
                          color: theme.colorScheme.surfaceContainerHighest,
                          child: Icon(IconsaxPlusLinear.video, color: theme.colorScheme.onSurfaceVariant),
                        )
                      : FladderImage(image: ImageData(path: image, key: image), decodeHeight: 200),
                ),
              ),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 2,
                  children: [
                    Text(
                      candidate.year == null ? candidate.name : '${candidate.name} (${candidate.year})',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                    ),
                    Text(source, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.primary)),
                    if ((candidate.overview ?? '').isNotEmpty)
                      OverviewText(
                        candidate.overview!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
