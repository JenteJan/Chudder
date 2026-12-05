import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/list_padding.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/look_panel.dart';
import 'package:chudder/widgets/shared/look_tile.dart';
import 'package:chudder/widgets/shared/anchored_surface.dart';

Future<void> showLibraryPlayOptions(
  BuildContext context,
  String label, {
  Function()? playVideos,
  Function()? playMusic,
  Function()? viewGallery,
}) {
  final availableActions = [playVideos, playMusic, viewGallery].whereType<Function()>().toList();
  if (availableActions.length == 1) {
    availableActions.first.call();
    return Future.value();
  }

  return showAnchoredDialog(
      context: context,
      builder: (context) => LibraryPlayOptions(
            label: label,
            playVideos: playVideos,
            playMusic: playMusic,
            viewGallery: viewGallery,
          ));
}

class LibraryPlayOptions extends ConsumerWidget {
  final String label;
  final Function()? playVideos;
  final Function()? playMusic;
  final Function()? viewGallery;
  const LibraryPlayOptions({
    required this.label,
    required this.playVideos,
    required this.playMusic,
    required this.viewGallery,
    super.key,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final dPad = AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad;
    return LookDialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 500),
        child: Padding(
          padding: const EdgeInsets.all(12.0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: LookPanel.titleStyle(context),
              ),
              const Divider(),
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // The remote lands on the first; a pointer or a finger
                  // does not need the focus mark on a tile it has not chosen.
                  if (playVideos != null)
                    LookTile(
                      autofocus: dPad,
                      title: Text(context.localized.playVideos),
                      onTap: () {
                        Navigator.of(context).pop();
                        playVideos?.call();
                      },
                    ),
                  if (playMusic != null)
                    LookTile(
                      autofocus: dPad && playVideos == null,
                      title: Text(context.localized.playMusic),
                      onTap: () {
                        Navigator.of(context).pop();
                        playMusic?.call();
                      },
                    ),
                  if (viewGallery != null)
                    LookTile(
                      autofocus: dPad && playVideos == null && playMusic == null,
                      title: Text(context.localized.viewPhotos),
                      onTap: () {
                        Navigator.of(context).pop();
                        viewGallery?.call();
                      },
                    )
                ].addInBetween(const SizedBox(height: 4)),
              )
            ],
          ),
        ),
      ),
    );
  }
}
