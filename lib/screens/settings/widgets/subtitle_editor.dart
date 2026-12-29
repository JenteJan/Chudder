import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/models/settings/subtitle_settings_model.dart';
import 'package:chudder/providers/settings/subtitle_settings_provider.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/screens/video_player/components/video_subtitle_controls.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/blur_placeholder_image.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/look_icon_button.dart';

class SubtitleEditor extends ConsumerStatefulWidget {
  const SubtitleEditor({super.key});

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _SubtitleEditorState();
}

class _SubtitleEditorState extends ConsumerState<SubtitleEditor> {
  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(subtitleSettingsProvider);
    final cameraArea = ref.watch(videoPlayerSettingsProvider.select((value) => value.usesCameraArea));
    final padding = MediaQuery.paddingOf(context);
    final fakeText = context.localized.subtitleConfiguratorPlaceHolder;

    final preview = AspectRatio(
      aspectRatio: 2.1,
      child: Stack(
        children: [
          Padding(
            padding: cameraArea ? EdgeInsets.zero : EdgeInsets.only(left: padding.left, right: padding.right),
            child: Center(
              child: AspectRatio(
                aspectRatio: 2.1,
                child: Card(
                  child: Image(image: blurHashImage('LEF}}|0000~p8w~W%N4n~pIU4o%g', size: 32), fit: BoxFit.fill),
                ),
              ),
            ),
          ),
          SubtitleText(subModel: settings, padding: padding, offset: settings.verticalOffset, text: fakeText),
        ],
      ),
    );

    return Padding(
      // Clear of the side bar, which stays up over it.
      padding: EdgeInsetsDirectional.only(top: padding.top, start: AdaptiveLayout.of(context).sideBarWidth),
      child: Dialog.fullscreen(
        backgroundColor: Theme.of(context).colorScheme.surface,
        child: Column(
          children: [
            Row(
              children: [
                const LookBackButton(),
                Expanded(
                  child: Text(
                    context.localized.subtitleConfigurator,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.headlineMedium,
                  ),
                ),
              ],
            ),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  // Taller than wide - a phone in the hand, a narrow window -
                  // the picture goes over the controls: beside them neither
                  // had room.
                  if (constraints.maxWidth < 700 || constraints.maxWidth < constraints.maxHeight) {
                    return Column(
                      children: [
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          child: ConstrainedBox(
                            constraints: BoxConstraints(maxHeight: constraints.maxHeight * 0.4),
                            child: preview,
                          ),
                        ),
                        Expanded(
                          child: Padding(
                            padding: EdgeInsets.fromLTRB(12, 4, 12, 12 + padding.bottom),
                            child: const Align(alignment: Alignment.topCenter, child: VideoSubtitleControls()),
                          ),
                        ),
                      ],
                    );
                  }
                  // A phone on its side has no height to give away.
                  final low = constraints.maxHeight < 480;
                  return Row(
                    children: [
                      Expanded(flex: 3, child: preview),
                      Expanded(
                        flex: 2,
                        child: Padding(
                          padding: EdgeInsets.only(right: padding.right, bottom: padding.bottom).add(
                            low ? const EdgeInsets.fromLTRB(12, 0, 12, 8) : const EdgeInsets.fromLTRB(32, 32, 32, 32),
                          ),
                          child: const VideoSubtitleControls(),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
