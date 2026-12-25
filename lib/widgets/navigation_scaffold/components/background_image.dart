import 'package:flutter/material.dart';

import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/images_models.dart';
import 'package:chudder/models/settings/client_settings_model.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/util/fladder_image.dart';

final _backgroundImageProvider = StateProvider<ImageData?>((ref) => null);

class BackgroundImage extends ConsumerStatefulWidget {
  final List<ItemBaseModel> items;
  final List<ImagesData> images;
  const BackgroundImage({this.items = const [], this.images = const [], super.key});

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _BackgroundImageState();
}

class _BackgroundImageState extends ConsumerState<BackgroundImage> {
  /// The item whose backdrop was last fetched, so the same item is not fetched
  /// again when the list it sits in is merely handed over anew.
  String? _fetchedItemId;

  @override
  void initState() {
    super.initState();
    updateItems();
  }

  @override
  void didUpdateWidget(covariant BackgroundImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.items.equals(widget.items) || !oldWidget.images.equals(widget.images)) {
      updateItems();
    }
  }

  void updateItems() {
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final enabled = ref.read(
        clientSettingsProvider.select((value) => value.backgroundImage != BackgroundType.disabled),
      );
      if (!enabled || !mounted) return;

      ImageData? newImage;

      if (widget.images.isNotEmpty) {
        newImage = widget.images.shuffled().firstOrNull?.randomBackDrop;
      } else if (widget.items.isNotEmpty) {
        final randomItem = widget.items.shuffled().firstOrNull;
        final itemId = switch (randomItem?.type) {
          FladderItemType.folder => randomItem?.id,
          FladderItemType.series => randomItem?.parentId ?? randomItem?.id,
          _ => randomItem?.id,
        };

        if (itemId != null && itemId != _fetchedItemId) {
          _fetchedItemId = itemId;
          newImage = _ownBackdrop(randomItem, itemId);
          if (newImage == null) {
            final apiResponse = await ref.read(jellyApiProvider).usersUserIdItemsItemIdGet(itemId: itemId);

            newImage = apiResponse.body?.parentBaseModel.getPosters?.randomBackDrop ??
                apiResponse.body?.getPosters?.randomBackDrop ??
                apiResponse.body?.getPosters?.primary;
          }
        }
      }

      if (newImage != null && mounted) {
        ref.read(_backgroundImageProvider.notifier).state = newImage;
      }
    });
  }

  /// The backdrop the list already has of a film or a show, whose own it is.
  /// What else can be picked may have its parent's, which the list does not
  /// always say.
  ImageData? _ownBackdrop(ItemBaseModel? item, String wantedId) {
    if (item == null || item.id != wantedId) return null;
    if (item.type != FladderItemType.movie && item.type != FladderItemType.series) return null;
    final images = item.images;
    return images?.backDrop?.isNotEmpty == true ? images?.randomBackDrop : null;
  }

  /// The picture on screen, and how many there have been.
  String? _shownKey;
  int _shown = 0;

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(clientSettingsProvider.select((value) => value.backgroundImage));
    final enabled = settings != BackgroundType.disabled;
    final image = ref.watch(_backgroundImageProvider);

    if (!enabled || image == null) return const SizedBox.shrink();

    final backgroundOpacity = ref.watch(clientSettingsProvider.select((value) => value.backgroundImage.opacityValues));
    // A picture of its own each time it changes, even back to one still
    // fading out: keyed by the picture, A to B and back to A within the fade
    // had two children with one key.
    if (image.key != _shownKey) {
      _shownKey = image.key;
      _shown++;
    }

    return RepaintBoundary(
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 250),
        child: Container(
          key: ValueKey(_shown),
          foregroundDecoration: BoxDecoration(
            color: Theme.of(context).scaffoldBackgroundColor.withValues(alpha: backgroundOpacity),
          ),
          child: FladderImage(
            image: image,
            fit: BoxFit.cover,
            decodeHeight: 64,
            blurOnly: settings == BackgroundType.blurred,
          ),
        ),
      ),
    );
  }
}
