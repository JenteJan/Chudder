import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/fladder_slider.dart';
import 'package:chudder/widgets/shared/look_icon_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The poster size slider in a page's bar, shown when the setting to scale
/// posters by hand is on.
///
/// [grid] is a grid's page - a library - which moves the grid poster size:
/// the size it shows starts at the poster size, moving it sets the grid's own
/// apart, and the button beside it makes the grid follow the poster size
/// again.
class PosterSizeWidget extends ConsumerWidget {
  final Color? iconColor;
  final double width;
  final bool grid;
  const PosterSizeWidget({this.width = 150, this.iconColor, this.grid = false, super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(clientSettingsProvider.select((value) => value.pinchPosterZoom))) {
      final notifier = ref.read(clientSettingsProvider.notifier);
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Tooltip(
            message: grid ? context.localized.settingsGridPosterSize : context.localized.settingsPosterSize,
            child: LookIconButton(
              content: iconColor ?? Theme.of(context).colorScheme.onSurface,
              onTap: () => grid ? notifier.setGridPosterSize(null) : notifier.setPosterSize(1),
              icon: const Icon(Icons.photo_size_select_large_rounded),
            ),
          ),
          SizedBox(
            width: width,
            child: FladderSlider(
              value: ref.watch(
                clientSettingsProvider.select((value) => grid ? value.gridPosterMultiplier : value.posterSize),
              ),
              min: 0.5,
              divisions: 12,
              max: 1.5,
              onChanged: (value) => grid ? notifier.setGridPosterSize(value) : notifier.setPosterSize(value),
            ),
          ),
        ],
      );
    } else {
      return Container();
    }
  }
}
