import 'dart:async';

import 'package:flutter/material.dart';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/widgets/shared/search_field.dart';
import 'package:chudder/providers/seerr_api_provider.dart';
import 'package:chudder/providers/seerr_search_provider.dart';
import 'package:chudder/screens/shared/default_alert_dialog.dart';
import 'package:chudder/seerr/seerr_models.dart';
import 'package:chudder/seerr/tmdb_images.dart';
import 'package:chudder/theme.dart';
import 'package:chudder/util/custom_cache_manager.dart';
import 'package:chudder/util/debouncer.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/refresh_state.dart';
import 'package:chudder/widgets/shared/adaptive_range_input.dart';
import 'package:chudder/widgets/shared/ensure_visible.dart';
import 'package:chudder/widgets/shared/look_panel.dart';
import 'package:chudder/widgets/shared/look_tile.dart';

import 'package:chudder/widgets/shared/look_spinner.dart';
import 'package:chudder/widgets/shared/anchored_surface.dart';
import 'package:chudder/widgets/shared/empty_state.dart';
String yearLabel(BuildContext context, (int? minYear, int? maxYear) yearRange) {
  final minYear = yearRange.$1;
  final maxYear = yearRange.$2;

  if (minYear == null && maxYear == null) return context.localized.year(1);
  if (minYear != null && maxYear != null) return '${context.localized.year(1)}: $minYear-$maxYear';
  if (minYear != null) return '${context.localized.year(1)}: $minYear+';
  return '${context.localized.year(1)}: <=$maxYear';
}

String ratingLabel(BuildContext context, SeerrFilterModel filters) {
  final minRating = filters.voteAverageGte;
  final maxRating = filters.voteAverageLte;

  if (minRating == null && maxRating == null) return context.localized.rating(1);
  if (minRating != null && maxRating != null) {
    return '${context.localized.rating(1)}: ${minRating.toStringAsFixed(1)}-${maxRating.toStringAsFixed(1)}';
  }
  if (minRating != null) return '${context.localized.rating(1)}: ${minRating.toStringAsFixed(1)}+';
  return '${context.localized.rating(1)}: <=${maxRating?.toStringAsFixed(1)}';
}

String runtimeLabel(BuildContext context, SeerrFilterModel filters) {
  final minRuntime = filters.runtimeGte;
  final maxRuntime = filters.runtimeLte;

  if (minRuntime == null && maxRuntime == null) return context.localized.runTime;
  if (minRuntime != null && maxRuntime != null) return '${context.localized.runTime}: $minRuntime-$maxRuntime';
  if (minRuntime != null) return '${context.localized.runTime}: $minRuntime+';
  return '${context.localized.runTime}: <=$maxRuntime';
}

Future<void> openSearchModeDialog(
  BuildContext context,
  SeerrSearch notifier,
  SeerrSearchMode selectedMode,
) async {
  return showAnchoredDialog(
    context: context,
    builder: (dialogContext) {
      return LookAlertDialog(
        title: Text(context.localized.search),
        content: SizedBox(
          width: MediaQuery.sizeOf(context).width * 0.65,
          child: ListView(
            shrinkWrap: true,
            children: SeerrSearchMode.values
                .map(
                  (mode) => LookTile.checkbox(
                    value: mode == selectedMode,
                    title: Row(spacing: 8, children: [Icon(mode.icon), Text(mode.label(context))]),
                    onTap: () {
                      Navigator.pop(dialogContext);
                      notifier.setSearchMode(mode);
                      context.refreshData();
                    },
                  ),
                )
                .toList(),
          ),
        ),
      );
    },
  );
}

Future<void> openYearDialog(
  BuildContext context,
  Function(int? first, int? last) onYearRangeSelected,
  (int? minYear, int? maxYear) yearRange, {
  (int? minYear, int? maxYear)? fullYearRange,
}) async {
  final currentYear = DateTime.now().year;
  final sliderMin = fullYearRange?.$1 ?? currentYear - 100;
  final sliderMax = fullYearRange?.$2 ?? currentYear + 10;

  return _showRangeDialog(
    context: context,
    title: context.localized.year(1),
    min: sliderMin.toDouble(),
    max: sliderMax.toDouble(),
    initialStart: yearRange.$1?.toDouble(),
    initialEnd: yearRange.$2?.toDouble(),
    divisions: 110,
    wholeNumbers: true,
    allowEmpty: true,
    labelsBuilder: (start, end) => RangeLabels(
      (start ?? sliderMin).toStringAsFixed(0),
      (end ?? sliderMax).toStringAsFixed(0),
    ),
    summaryBuilder: (start, end) => [
      start?.toStringAsFixed(0) ?? context.localized.none,
      end?.toStringAsFixed(0) ?? context.localized.none,
    ].join(' - '),
    onClear: () async {
      onYearRangeSelected(null, null);
      await context.refreshData();
    },
    onSave: (start, end) async {
      onYearRangeSelected(
        start?.round(),
        end?.round(),
      );
      await context.refreshData();
    },
  );
}

Future<void> openRatingDialog(
  BuildContext context,
  SeerrSearch notifier,
  SeerrFilterModel filters,
) {
  return _showRangeDialog(
    context: context,
    title: context.localized.rating(1),
    min: 0,
    max: 10,
    initialStart: filters.voteAverageGte ?? 0,
    initialEnd: filters.voteAverageLte ?? 10,
    divisions: 100,
    labelsBuilder: (start, end) => RangeLabels(
      (start ?? 0).toStringAsFixed(1),
      (end ?? 10).toStringAsFixed(1),
    ),
    wholeNumbers: false,
    summaryBuilder: (start, end) => '${(start ?? 0).toStringAsFixed(1)} - ${(end ?? 10).toStringAsFixed(1)}',
    onClear: () async {
      notifier.setVoteAverageRange(null, null);
      await context.refreshData();
    },
    onSave: (start, end) async {
      notifier.setVoteAverageRange(
        (start ?? 0) > 0 ? start : null,
        (end ?? 10) < 10 ? end : null,
      );
      await context.refreshData();
    },
  );
}

Future<void> openRuntimeDialog(
  BuildContext context,
  SeerrSearch notifier,
  SeerrFilterModel filters,
) {
  return _showRangeDialog(
    context: context,
    title: context.localized.runtimeMinutesTitle,
    min: 0,
    max: 300,
    initialStart: (filters.runtimeGte ?? 0).toDouble(),
    initialEnd: (filters.runtimeLte ?? 300).toDouble(),
    divisions: 60,
    labelsBuilder: (start, end) => RangeLabels(
      context.localized.minutesShort((start ?? 0).round()),
      context.localized.minutesShort((end ?? 300).round()),
    ),
    summaryBuilder: (start, end) => context.localized.runtimeRangeMinutes(
      (start ?? 0).round(),
      (end ?? 300).round(),
    ),
    wholeNumbers: true,
    allowEmpty: true,
    onClear: () async {
      notifier.setRuntimeRange(null, null);
      await context.refreshData();
    },
    onSave: (start, end) async {
      notifier.setRuntimeRange(
        (start ?? 0) > 0 ? start?.round() : null,
        (end ?? 300) < 300 ? end?.round() : null,
      );
      await context.refreshData();
    },
  );
}

Future<void> openSortDialog(
  BuildContext context,
  SeerrSearch notifier,
  SeerrFilterModel filters,
) async {
  return showAnchoredDialog(
    context: context,
    builder: (dialogContext) {
      return LookAlertDialog(
        title: Text(context.localized.sortBy),
        content: SizedBox(
          width: MediaQuery.sizeOf(context).width * 0.65,
          child: ListView(
            shrinkWrap: true,
            children: SeerrSortBy.values
                .map(
                  (sortBy) => LookTile.checkbox(
                    value: sortBy == filters.sortBy,
                    title: Text(sortBy.label(context)),
                    onTap: () {
                      if (sortBy != filters.sortBy) {
                        notifier.setSortBy(sortBy);
                        Navigator.pop(dialogContext);
                        context.refreshData();
                      }
                    },
                  ),
                )
                .toList(),
          ),
        ),
      );
    },
  );
}

Future<void> openWatchRegionDialog(
  BuildContext context,
  SeerrSearch notifier,
  SeerrFilterModel filters,
  List<SeerrWatchProviderRegion> watchRegions,
) async {
  final rootContext = context;
  final currentRegion = (filters.watchRegion ?? 'US').toUpperCase();
  final regionDisplayNames = <SeerrWatchProviderRegion, String>{
    for (final region in watchRegions) region: region.englishName ?? region.nativeName ?? region.iso31661 ?? '',
  };
  final sortedRegions = [...watchRegions]..sort((a, b) => regionDisplayNames[a]!.compareTo(regionDisplayNames[b]!));

  return showAnchoredDialog(
    context: context,
    builder: (dialogContext) {
      return LookAlertDialog(
        title: Text(context.localized.countryRegion),
        // Some 250 regions: a list that scrolls itself builds the ones in
        // view, where the dialog's own scroll view built every one.
        contentScrolls: true,
        content: SizedBox(
          width: MediaQuery.sizeOf(context).width * 0.65,
          child: ListView(
            children: sortedRegions.map(
              (region) {
                final code = (region.iso31661 ?? 'US').toUpperCase();
                final isSelected = code == currentRegion;
                return Builder(builder: (context) {
                  return LookTile.checkbox(
                    value: isSelected,
                    selected: isSelected,
                    title: Text('${region.englishName ?? region.nativeName ?? region.iso31661 ?? ''} ($code)'),
                    onFocusChanged: (value) {
                      if (value) {
                        context.ensureVisible();
                      }
                    },
                    onTap: () async {
                      await notifier.setWatchRegionWithoutSubmit(code);
                      if (dialogContext.mounted) Navigator.pop(dialogContext);
                      await rootContext.refreshData();
                    },
                  );
                });
              },
            ).toList(),
          ),
        ),
      );
    },
  );
}

Future<void> _showRangeDialog({
  required BuildContext context,
  required String title,
  required double min,
  required double max,
  required double? initialStart,
  required double? initialEnd,
  required bool wholeNumbers,
  bool allowEmpty = false,
  int? divisions,
  RangeLabels Function(double? start, double? end)? labelsBuilder,
  String Function(double? start, double? end)? summaryBuilder,
  required Future<void> Function(double? start, double? end) onSave,
  Future<void> Function()? onClear,
}) {
  double? currentStart = initialStart;
  double? currentEnd = initialEnd;

  String defaultSummary(double? start, double? end) {
    if (wholeNumbers) {
      return '${(start ?? min).round()} - ${(end ?? max).round()}';
    }
    return '${(start ?? min).toStringAsFixed(1)} - ${(end ?? max).toStringAsFixed(1)}';
  }

  RangeLabels? buildLabels() {
    if (labelsBuilder == null) return null;
    return labelsBuilder(currentStart, currentEnd);
  }

  void handleRangeChange(double? start, double? end) {
    double? newStart = start;
    double? newEnd = end;

    if (newStart == null && allowEmpty) {
      currentStart = null;
    } else if (newStart != null) {
      newStart = newStart.clamp(min, max).toDouble();
      if (currentEnd != null && newStart > currentEnd!) {
        newStart = currentEnd;
      }
      currentStart = newStart;
    }

    if (newEnd == null && allowEmpty) {
      currentEnd = null;
    } else if (newEnd != null) {
      newEnd = newEnd.clamp(min, max).toDouble();
      if (newStart != null && newStart > newEnd) {
        newEnd = newStart;
      }
      currentEnd = newEnd;
    }
  }

  return showAnchoredDialog(
    context: context,
    builder: (dialogContext) {
      return StatefulBuilder(
        builder: (context, setState) {
          return LookAlertDialog(
            title: Text(title),
            content: SizedBox(
              width: MediaQuery.sizeOf(context).width * 0.65,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                spacing: 12,
                children: [
                  Text((summaryBuilder ?? defaultSummary)(currentStart, currentEnd)),
                  AdaptiveRangeInput(
                    min: min,
                    max: max,
                    start: currentStart,
                    end: currentEnd,
                    divisions: divisions,
                    labels: buildLabels(),
                    wholeNumbers: wholeNumbers,
                    allowEmpty: allowEmpty,
                    onChanged: (start, end) {
                      setState(() {
                        handleRangeChange(start, end);
                      });
                    },
                  ),
                ],
              ),
            ),
            actions: [
              if (onClear != null)
                _ClearFilterAction(
                  onTap: () {
                    Navigator.pop(dialogContext);
                    unawaited(onClear());
                  },
                ),
              LookDialogAction.cancel(
                label: context.localized.cancel,
                onTap: () => Navigator.pop(dialogContext),
              ),
              LookDialogAction(
                label: context.localized.save,
                onTap: () {
                  Navigator.pop(dialogContext);
                  unawaited(onSave(currentStart, currentEnd));
                },
              ),
            ],
          );
        },
      );
    },
  );
}

Future<void> openStudioDialog(
  BuildContext context,
  SeerrSearch notifier,
  SeerrFilterModel filters,
) async {
  return showAnchoredDialog(
    context: context,
    builder: (dialogContext) {
      return _StudioSearchDialog(
        notifier: notifier,
        parentContext: context,
        selectedStudio: filters.studio,
      );
    },
  );
}

class _StudioSearchDialog extends ConsumerStatefulWidget {
  final SeerrSearch notifier;
  final BuildContext parentContext;
  final SeerrCompany? selectedStudio;

  const _StudioSearchDialog({
    required this.notifier,
    required this.parentContext,
    this.selectedStudio,
  });

  @override
  ConsumerState<_StudioSearchDialog> createState() => _StudioSearchDialogState();
}

class _StudioSearchDialogState extends ConsumerState<_StudioSearchDialog> {
  late final TextEditingController _searchController = TextEditingController(text: widget.selectedStudio?.name ?? '');
  final Debouncer _debouncer = Debouncer(const Duration(milliseconds: 500));
  List<SeerrCompany> _searchResults = [];
  bool _isSearching = false;
  SeerrCompany? _selectedStudio;

  @override
  void initState() {
    super.initState();
    _selectedStudio = widget.selectedStudio;
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _performSearch(String query) async {
    if (query.isEmpty) {
      setState(() {
        _searchResults = [];
      });
      return;
    }

    setState(() => _isSearching = true);
    try {
      final api = ref.read(seerrApiProvider);
      final response = await api.searchCompany(query: query);
      setState(() {
        _searchResults = response.body?.results ?? [];
      });
    } catch (error) {
      setState(() => _searchResults = []);
    } finally {
      setState(() => _isSearching = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return LookAlertDialog(
      title: Text(context.localized.studio(1)),
      content: SizedBox(
        width: MediaQuery.sizeOf(context).width * 0.65,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SearchField(
              controller: _searchController,
              onChanged: (value) {
                _debouncer.run(() {
                  _performSearch(value);
                });
              },
              onCleared: () => _performSearch(''),
            ),
            const SizedBox(height: 16),
            if (_isSearching)
              const SizedBox(
                height: 200,
                child: Center(child: LookSpinner()),
              )
            else if (_searchResults.isEmpty)
              noResultsState(context, query: _searchController.text, dense: true)
            else
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: _searchResults.map(
                    (studio) {
                      final selected = _selectedStudio?.id == studio.id;
                      return LookTile(
                        selected: selected,
                        title: Text(studio.name),
                        trailing: studio.logoUrl != null
                            ? Container(
                                width: 120,
                                height: 40,
                                padding: const EdgeInsets.all(4),
                                decoration: BoxDecoration(
                                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                                  borderRadius: FladderTheme.smallShape.borderRadius,
                                ),
                                child: CachedNetworkImage(
                                  // At most 112 wide; the studio's own page shows it large.
                                  imageUrl: tmdbImageAt(studio.logoUrl!, TmdbSize.w300),
                                  cacheManager: CustomCacheManager.instance,
                                  fit: BoxFit.contain,
                                  errorWidget: (context, url, error) {
                                    return const Icon(IconsaxPlusBold.building);
                                  },
                                ),
                              )
                            : const Icon(IconsaxPlusBold.building),
                        onTap: () {
                          setState(() => _selectedStudio = studio);
                        },
                      );
                    },
                  ).toList(),
                ),
              ),
          ],
        ),
      ),
      actions: [
        if (_selectedStudio != null)
          _ClearFilterAction(
            onTap: () {
              widget.notifier.setStudio(null);
              Navigator.pop(context);
              unawaited(widget.parentContext.refreshData());
            },
          ),
        LookDialogAction.cancel(
          label: context.localized.cancel,
          onTap: () => Navigator.pop(context),
        ),
        LookDialogAction(
          label: context.localized.save,
          onTap: () {
            widget.notifier.setStudio(_selectedStudio);
            Navigator.pop(context);
            unawaited(widget.parentContext.refreshData());
          },
        ),
      ],
    );
  }
}

/// Clearing a filter in a filter dialog: a thing of its own, not a second
/// cancel - the look's secondary button with an eraser, at the dialog
/// buttons' size, so it does not read as the cancel beside it.
class _ClearFilterAction extends StatelessWidget {
  const _ClearFilterAction({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return LookDialogAction.secondary(
      label: context.localized.clear,
      icon: const Icon(IconsaxPlusLinear.eraser_1),
      onTap: onTap,
    );
  }
}
