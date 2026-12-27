import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/providers/dashboard_provider.dart';
import 'package:chudder/providers/hidden_series_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/screens/shared/fladder_notification_overlay.dart';
import 'package:chudder/util/action_site.dart';
import 'package:chudder/util/hidden_series.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/refresh_state.dart';

/// Takes [item] out of Continue watching: its resume point cleared on the
/// server. The rows are asked for again, as the server now sees them.
///
/// Finishes when the page it started on has gone (see [ActionSite]): the menu
/// that started it may close before the server answers.
Future<void> removeFromContinueWatching(
  BuildContext context,
  ItemBaseModel item, {
  void Function(UserData? newData)? onUserDataChanged,
}) async {
  final site = ActionSite.of(context);
  try {
    final response = await site.read(userProvider.notifier).clearResumePoint(item.id);
    // Offline or refused nothing was cleared (and the user was told so):
    // nothing to ask the server for again.
    if (response == null || !response.isSuccessful) return;
    final data = response.body;
    if (data != null) onUserDataChanged?.call(data);
  } catch (_) {
    site.snack(site.l10n.somethingWentWrong);
    return;
  }
  site.read(dashboardProvider.notifier).refetchContinue().ignore();
  await site.refreshAfterMark(item);
}

/// The show's name, as the hidden list shows it.
String _seriesName(ItemBaseModel item) => switch (item) {
  EpisodeModel episode => episode.seriesName ?? episode.parentBaseModel.name,
  _ => item.name,
};

/// Hides [item]'s show from Next up and Continue watching on every device of
/// the account - or puts it back when it is hidden.
Future<void> toggleSeriesInNextUp(BuildContext context, WidgetRef ref, ItemBaseModel item) async {
  final seriesId = seriesIdOf(item);
  if (seriesId == null) return;
  final notifier = ref.read(hiddenSeriesProvider.notifier);
  final name = _seriesName(item);
  if (ref.read(hiddenSeriesIdsProvider).contains(seriesId)) {
    notifier.unhide(seriesId);
    FladderSnack.show(context.localized.seriesBackInNextUp(name), context: context);
  } else {
    notifier.hide(seriesId, name);
    FladderSnack.show(context.localized.seriesHiddenFromNextUp(name), context: context);
  }
  if (context.mounted) await context.refreshData();
}
