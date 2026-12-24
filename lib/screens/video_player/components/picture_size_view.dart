import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/models/playback/picture_size.dart';
import 'package:chudder/providers/picture_size_provider.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/video_player/components/portrait_player_layout.dart';
import 'package:chudder/util/localization_helper.dart';

/// The picture size chosen, as it applies to the screen as it is held.
PictureChoice watchPictureChoice(BuildContext context, WidgetRef ref) => PictureChoice(
  ref.watch(videoPlayerSettingsProvider.select((value) => value.wantedPictureSize)),
  filled: ref.watch(pictureFilledProvider),
  upright: MediaQuery.orientationOf(context) == Orientation.portrait,
  inBand: portraitSplitFor(context, ref),
);

/// What the menu says about the picture size of the film playing.
class PictureNow {
  const PictureNow({required this.choice, required this.video, required this.area});

  factory PictureNow.watch(BuildContext context, WidgetRef ref) {
    final fromServer = ref.watch(playBackModel.select((value) => serverPictureSize(value?.mediaStreams)));
    return PictureNow.on(
      context,
      choice: watchPictureChoice(context, ref),
      video: ref.watch(videoPlayerProvider).shownVideoSize?.value ?? fromServer,
      camera: ref.watch(videoPlayerSettingsProvider.select((value) => value.usesCameraArea)),
    );
  }

  /// On the screen [context] is on, with or without the room around the
  /// [camera].
  factory PictureNow.on(
    BuildContext context, {
    required PictureChoice choice,
    required Size? video,
    required bool camera,
  }) {
    // The screen's own, not the menu's: a panel takes the insets off.
    final screen = MediaQueryData.fromView(View.of(context));
    final Size area;
    if (!choice.upright) {
      area = Size(screen.size.width - (camera ? 0 : screen.padding.horizontal), screen.size.height);
    } else if (choice.appliesTo(video)) {
      area = portraitVideoRect(screen.size, screen.padding, video).size;
    } else {
      // Where the choice takes effect: on its side.
      area = Size(screen.size.height - (camera ? 0 : screen.padding.top), screen.size.width);
    }
    return PictureNow(choice: choice, video: video, area: area);
  }

  final PictureChoice choice;
  final Size? video;
  final Size area;

  bool get applies => choice.appliesTo(video);

  /// As it is laid out now.
  BoxFit get fit => choice.fitFor(video, area);

  /// What filling cuts off, in whole percents; null for a film whose shape is
  /// not known.
  int? get cutPercent {
    final cut = pictureCutOff(video, area);
    return cut == null ? null : (cut * 100).round();
  }

  String description(BuildContext context, PictureSize size) {
    final localized = context.localized;
    final cut = cutPercent;
    return switch (size) {
      PictureSize.automatic => [
        localized.pictureSizeAutomaticDesc((automaticCutLimit * 100).round()),
        if (cut != null && applies)
          PictureChoice(PictureSize.automatic, upright: choice.upright, inBand: choice.inBand).fitFor(video, area) ==
                  BoxFit.cover
              ? localized.pictureSizeAutomaticFills
              : localized.pictureSizeAutomaticWhole,
      ].join(' '),
      PictureSize.whole => localized.pictureSizeWholeDesc,
      PictureSize.fill => switch (cut) {
        null => localized.pictureSizeFillDesc,
        0 => localized.pictureSizeFillNothing,
        _ => localized.pictureSizeFillCuts(cut),
      },
      PictureSize.stretch => localized.pictureSizeStretchDesc,
    };
  }

  /// Over the choices, when the one picked is not what is on screen.
  String? note(BuildContext context) {
    if (!applies) return context.localized.pictureSizeUpright;
    if (choice.filled != null) return context.localized.pictureSizePinched(choice.size.label(context));
    return null;
  }
}

extension PictureSizeLabel on PictureSize {
  /// On the menu's tile, under its caption: [label] was cut off there.
  String shortLabel(BuildContext context) => switch (this) {
    PictureSize.whole => context.localized.pictureSizeWholeShort,
    PictureSize.fill => context.localized.pictureSizeFillShort,
    _ => label(context),
  };

  String label(BuildContext context) => switch (this) {
    PictureSize.automatic => context.localized.pictureSizeAutomatic,
    PictureSize.whole => context.localized.pictureSizeWhole,
    PictureSize.fill => context.localized.pictureSizeFill,
    PictureSize.stretch => context.localized.pictureSizeStretch,
  };
}
