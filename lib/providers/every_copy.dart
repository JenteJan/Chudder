import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';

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

/// Picking an item out of a provider, where a new copy of it is news.
extension WatchEveryCopy on WidgetRef {
  /// [WidgetRef.watch] of `provider.select(selector)`, but rebuilding for
  /// every new copy of what [selector] picks rather than for an unequal one.
  ///
  /// A select passes a value on only when it is not `==` the last, and hands
  /// back the last one it passed on. An item equals every copy of the same
  /// item, so the playing episode made a favourite, or filled in once its
  /// full details came, stayed the copy the widget first saw. Picking the
  /// same object again is still no change, so the writes that leave the item
  /// alone cost nothing more than before.
  SelectedT watchEveryCopy<StateT, SelectedT>(
    ProviderListenable<StateT> provider,
    SelectedT Function(StateT value) selector,
  ) => watch(provider.select((value) => _Copy(selector(value)))).value;
}

/// One object, equal only to itself.
final class _Copy<ValueT> {
  const _Copy(this.value);

  final ValueT value;

  @override
  bool operator ==(Object other) =>
      other is _Copy<ValueT> && identical(other.value, value);

  @override
  int get hashCode => identityHashCode(value);
}
