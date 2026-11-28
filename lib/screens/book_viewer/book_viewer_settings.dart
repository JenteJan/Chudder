import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/providers/settings/book_viewer_settings_provider.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/string_extensions.dart';
import 'package:chudder/widgets/shared/enum_selection.dart';
import 'package:chudder/widgets/shared/fladder_slider.dart';
import 'package:chudder/widgets/shared/item_actions.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/look_icon_button.dart';
import 'package:chudder/widgets/shared/look_tile.dart';
import 'package:chudder/widgets/shared/modal_bottom_sheet.dart';
import 'package:chudder/widgets/shared/modal_side_sheet.dart';

Future<void> showBookViewerSettings(
  BuildContext context,
) async {
  if (AdaptiveLayout.of(context).isDesktop) {
    // The side sheet's header names it, in every panel's title.
    return showModalSideSheet(
      context,
      header: Text(context.localized.bookReaderSettings),
      content: const BookViewerSettingsScreen(),
    );
  } else {
    return showLookModalBottomSheet(
      context: context,
      builder: (context) => LookSheet(
        title: context.localized.bookReaderSettings,
        child: const SingleChildScrollView(child: BookViewerSettingsScreen()),
      ),
    );
  }
}

class BookViewerSettingsScreen extends ConsumerWidget {
  const BookViewerSettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(bookViewerSettingsProvider);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!AdaptiveLayout.of(context).isDesktop) ...{
          ListTile(
            title: Row(
              children: [
                Text(context.localized.screenBrightness),
                Flexible(
                  child: Opacity(
                    opacity: settings.screenBrightness == null ? 0.5 : 1,
                    child: FladderSlider(
                      value: settings.screenBrightness ?? 1.0,
                      min: 0,
                      max: 1,
                      onChanged: (value) => ref.read(bookViewerSettingsProvider.notifier).setScreenBrightness(value),
                    ),
                  ),
                ),
                LookIconButton(
                  tooltip: context.localized.autoBrightness,
                  onTap: () => ref.read(bookViewerSettingsProvider.notifier).setScreenBrightness(null),
                  icon: Opacity(
                    opacity: settings.screenBrightness != null ? 0.5 : 1,
                    child: Icon(
                      Icons.brightness_auto_rounded,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                  ),
                )
              ],
            ),
          ),
        },
        ListTile(
          title: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: EnumSelection(
                  label: Text(context.localized.bookReadDirection),
                  current: settings.readDirection.name.toUpperCaseSplit(),
                  itemBuilder: (context) => ReadDirection.values
                      .map((value) => ItemActionButton(
                            label: Text(value.name.toUpperCaseSplit()),
                            action: () => ref
                                .read(bookViewerSettingsProvider.notifier)
                                .update((state) => state.copyWith(readDirection: value)),
                          ))
                      .toList(),
                ),
              ),
            ],
          ),
        ),
        ListTile(
          title: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: EnumSelection(
                  label: Text(context.localized.bookInitialZoom),
                  current: settings.initZoomState.name.toUpperCaseSplit(),
                  itemBuilder: (context) => InitZoomState.values
                      .map((value) => ItemActionButton(
                            label: Text(value.name.toUpperCaseSplit()),
                            action: () => ref
                                .read(bookViewerSettingsProvider.notifier)
                                .update((state) => state.copyWith(initZoomState: value)),
                          ))
                      .toList(),
                ),
              ),
            ],
          ),
        ),
        LookTile.toggle(
          value: settings.disableScrollOnZoom,
          title: Text(context.localized.bookDisableSlideWhenZoomed),
          onTap: () => ref
              .read(bookViewerSettingsProvider.notifier)
              .update((state) => state.copyWith(disableScrollOnZoom: !settings.disableScrollOnZoom)),
        ),
        LookTile.toggle(
          value: settings.cachePageZoom,
          title: Text(context.localized.bookCacheZoomState),
          onTap: () => ref
              .read(bookViewerSettingsProvider.notifier)
              .update((state) => state.copyWith(cachePageZoom: !settings.cachePageZoom)),
        ),
        LookTile.toggle(
          value: settings.keepPageZoom,
          title: Text(context.localized.bookKeepPageZoom),
          onTap: () => ref
              .read(bookViewerSettingsProvider.notifier)
              .update((state) => state.copyWith(keepPageZoom: !settings.keepPageZoom)),
        ),
      ],
    );
  }
}
