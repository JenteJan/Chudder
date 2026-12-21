import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/library_cache/library_cache.dart';
import 'package:chudder/providers/service_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

final itemDetailsProvider = StateNotifierProvider.autoDispose<ItemDetailsNotifier, ItemBaseModel?>((ref) {
  return ItemDetailsNotifier(ref);
});

class ItemDetailsNotifier extends StateNotifier<ItemBaseModel?> {
  ItemDetailsNotifier(this.ref) : super(null);

  final Ref ref;

  late final JellyService api = ref.read(jellyApiProvider);

  /// The thing as the device keeps it, to open its page on at once: see
  /// [LibraryCache.itemFor].
  ItemBaseModel? known(String itemId) => ref.read(libraryCacheProvider).itemFor(itemId, ref);

  Future<ItemBaseModel?> fetchDetails(String itemId) async {
    final response = await api.usersUserIdItemsItemIdGet(itemId: itemId);
    if (response.body == null) return null;
    return response.bodyOrThrow;
  }
}
