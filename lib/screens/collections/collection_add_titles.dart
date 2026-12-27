import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/screens/shared/add_titles/add_titles_dialog.dart';
import 'package:chudder/models/title_goal.dart';
import 'package:chudder/util/localization_helper.dart';

/// Whether the signed-in account may change collections: administrators, and
/// anyone the server allows to manage them.
bool canManageCollections(WidgetRef ref) {
  final policy = ref.read(userProvider)?.policy;
  return (policy?.isAdministrator ?? false) || (policy?.enableCollectionManagement ?? false);
}

/// Grows [collection] from its own page. True when something was added or
/// taken out, so the page fetches again.
Future<bool> showAddTitlesToCollection(
  BuildContext context, {
  required ItemBaseModel collection,
  required List<ItemBaseModel> members,
}) => showAddTitles(context, goal: collectionGoal(context, collection), members: members);

TitleGoal collectionGoal(BuildContext context, ItemBaseModel collection) {
  final wrong = context.localized.somethingWentWrong;
  return TitleGoal(
    id: collection.id,
    name: collection.name,
    icon: IconsaxPlusLinear.archive_add,
    suggested: context.localized.collectionSuggested,
    alike: collection.id,
    set: (container, items, {required inside}) async {
      final api = container.read(jellyApiProvider);
      final ids = items.map((item) => item.id).toList();
      final response = inside
          ? await api.collectionsCollectionIdItemsPost(collectionId: collection.id, ids: ids)
          : await api.collectionsCollectionIdItemsDelete(collectionId: collection.id, ids: ids);
      return response.isSuccessful ? null : '$wrong - (${response.statusCode})';
    },
  );
}
