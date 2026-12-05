import 'package:flutter/material.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/providers/film_collection_provider.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/shared/default_alert_dialog.dart';
import 'package:chudder/screens/shared/fladder_notification_overlay.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/look_panel.dart';
import 'package:chudder/widgets/shared/look_tile.dart';
import 'package:chudder/widgets/shared/anchored_surface.dart';

/// Opens the collection [item] is in; with more than one, asks which.
Future<void> openContainingCollection(BuildContext context, WidgetRef ref, ItemBaseModel item) async {
  // Taken before the wait: the press that asked is over by the time the
  // collections are known.
  final anchor = SurfaceAnchor.current;
  final collections = await ref.read(filmCollectionsProvider).containing(item);
  if (!context.mounted) return;
  if (collections.isEmpty) {
    FladderSnack.show(context.localized.notInAnyCollection, context: context);
    return;
  }
  final chosen = collections.length == 1
      ? collections.first
      : await showAnchoredDialog<({String id, String name})>(
          context: context,
          anchor: anchor,
          builder: (context) => ContainingCollectionsDialog(collections: collections),
        );
  if (chosen == null || !context.mounted) return;
  openCollection(context, chosen.id);
}

/// The page of the collection [id].
void openCollection(BuildContext context, String id) => context.router.push(DetailsRoute(id: id));

/// Which of the collections an item is in to go to.
class ContainingCollectionsDialog extends StatelessWidget {
  const ContainingCollectionsDialog({required this.collections, super.key});

  final List<({String id, String name})> collections;

  @override
  Widget build(BuildContext context) {
    return LookAlertDialog(
      title: Text(context.localized.goToCollection),
      contentPadding: const EdgeInsets.fromLTRB(12, 12, 12, 16),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (index, collection) in collections.indexed)
            LookTile(
              autofocus: index == 0,
              leading: const Icon(IconsaxPlusLinear.archive_book, size: 20),
              title: Text(collection.name),
              trailing: const Icon(IconsaxPlusLinear.arrow_right_3, size: 18),
              onTap: () => Navigator.of(context).pop(collection),
            ),
        ],
      ),
      actions: [
        LookDialogAction.cancel(
          label: context.localized.cancel,
          onTap: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }
}
