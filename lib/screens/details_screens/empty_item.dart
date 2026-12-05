import 'package:flutter/material.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/screens/shared/detail_scaffold.dart';
import 'package:chudder/screens/shared/media/components/poster_placeholder.dart';
import 'package:chudder/theme.dart';
import 'package:chudder/util/fladder_image.dart';
import 'package:chudder/util/item_base_model/item_base_model_extensions.dart';
import 'package:chudder/util/list_padding.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/router_extension.dart';
import 'package:chudder/util/string_extensions.dart';

class EmptyItem extends ConsumerWidget {
  final ItemBaseModel item;
  const EmptyItem({required this.item, super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return DetailScaffold(
      label: context.localized.empty,
      item: item,
      backDrops: item.images,
      actions: (context) => item.generateActions(
        context,
        ref,
        exclude: {
          ItemActions.play,
          ItemActions.playFromStart,
          ItemActions.details,
        },
        onDeleteSuccesFully: (item) {
          if (context.mounted) {
            context.router.popBack();
          }
        },
      ),
      content: (context, padding) => Center(
        child: Padding(
          padding: padding,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 350),
                child: AspectRatio(
                  aspectRatio: 0.67,
                  child: Card(
                    elevation: 6,
                    color: Theme.of(context).colorScheme.secondaryContainer,
                    shape: RoundedRectangleBorder(
                      side: BorderSide(
                        width: 1.0,
                        color: Colors.white.withValues(alpha: 0.10),
                      ),
                      borderRadius: FladderTheme.defaultShape.borderRadius,
                    ),
                    child: FladderImage(
                      image: item.getPosters?.primary ?? item.getPosters?.backDrop?.lastOrNull,
                      placeHolder: PosterPlaceholder(item: item),
                    ),
                  ),
                ),
              ),
              Text(
                item.title,
                style: Theme.of(context).textTheme.titleLarge,
              ),
              Text(context.localized.itemTypeNotSupported(item.jellyType?.name.capitalize() ?? '?')),
            ].addInBetween(const SizedBox(height: 32)),
          ),
        ),
      ),
    );
  }
}
