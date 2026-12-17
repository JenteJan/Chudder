import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/models/item_base_model.dart';

/// For a provider that holds one item, read and changed in place: every new
/// copy of the item reaches the page, not only a different item.
///
/// Riverpod 3 tells listeners about a new state only when it is not `==` the
/// old one, and an [ItemBaseModel] equals any other copy of the same item -
/// items compare by id. A film's page then never heard of a subtitle picked
/// on it, of its related row or of its new watched state: the copy holding
/// them was the same film.
mixin NotifiesEveryItem<ItemT extends ItemBaseModel?>
    on AnyNotifier<ItemT, ItemT> {
  @override
  bool updateShouldNotify(ItemT previous, ItemT next) =>
      !identical(previous, next);
}
