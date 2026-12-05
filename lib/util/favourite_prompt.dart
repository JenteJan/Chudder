import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/models/items/item_shared_models.dart' show UserData;
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/screens/shared/default_alert_dialog.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/look_panel.dart';
import 'package:chudder/widgets/shared/tv_dialog_frame.dart';

/// Toggles an item's favorite state, with episode smarts: favoriting an
/// episode asks — once per show — whether the user means the episode or the
/// whole show, and remembers the answer per show. Everything else (other
/// item types, un-favoriting) passes straight through.
///
/// Returns the item's own updated [UserData] when the item itself was
/// toggled, and null otherwise (dialog dismissed, request failed, or the
/// choice was "the show" — in which case the SHOW got favorited, a snackbar
/// says so, and the episode's own state is untouched on purpose).
Future<UserData?> setAsFavoriteWithPrompt(
  BuildContext context,
  WidgetRef ref,
  ItemBaseModel item,
  bool favorite,
) async {
  final seriesId = item is EpisodeModel ? item.parentId : null;
  if (!favorite || item is! EpisodeModel || seriesId == null || seriesId.isEmpty) {
    return (await ref.read(userProvider.notifier).setAsFavorite(favorite, item.id))?.body;
  }

  final remembered = ref.read(clientSettingsProvider).episodeFavoritePrefersShow[seriesId];
  bool? prefersShow = remembered;
  if (prefersShow == null) {
    prefersShow = await showTvDialog<bool>(
      context: context,
      builder: (context) => LookAlertDialog(
        title: Text(context.localized.favoritePromptTitle),
        content: Text(
          context.localized.favoritePromptBody(item.seriesName ?? context.localized.favoritePromptThisShow),
        ),
        actions: [
          LookDialogAction.cancel(
            label: context.localized.favoritePromptEpisode,
            onTap: () => Navigator.pop(context, false),
          ),
          LookDialogAction(label: context.localized.favoritePromptWholeShow, onTap: () => Navigator.pop(context, true)),
        ],
      ),
    );
    if (prefersShow == null) return null; // dismissed — do nothing
    final choice = prefersShow;
    ref.read(clientSettingsProvider.notifier).update(
          (state) => state.copyWith(
            episodeFavoritePrefersShow: {...state.episodeFavoritePrefersShow, seriesId: choice},
          ),
        );
  }

  if (prefersShow) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final seriesName = item.seriesName;
    final notice = seriesName == null
        ? context.localized.favoritePromptShowAddedUnnamed
        : context.localized.favoritePromptShowAdded(seriesName);
    final response = await ref.read(userProvider.notifier).setAsFavorite(true, seriesId);
    if (response?.isSuccessful == true) {
      messenger?.showSnackBar(SnackBar(content: Text(notice)));
    }
    return null;
  }
  return (await ref.read(userProvider.notifier).setAsFavorite(true, item.id))?.body;
}
