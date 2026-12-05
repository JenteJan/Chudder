import 'dart:ui';

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/widgets/shared/anchored_surface.dart';
import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/providers/session_info_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/util/clipboard_helper.dart';
import 'package:chudder/util/humanize_duration.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/look_icon_button.dart';
import 'package:chudder/widgets/shared/look_panel.dart';
import 'package:chudder/widgets/shared/look_section_label.dart';
import 'package:chudder/wrappers/players/player_states.dart';

Future<void> showVideoPlaybackInformation(BuildContext context) {
  return showAnchoredDialog<void>(
    context: context,
    width: 480,
    maxHeight: 640,
    builder: (context) => const _VideoPlaybackInformation(),
  );
}

/// What is playing and how: the player, what it reports, and how the server
/// delivers the file. The app's dialog, with the one header every panel has.
class _VideoPlaybackInformation extends ConsumerWidget {
  const _VideoPlaybackInformation();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final localized = context.localized;
    final playbackModel = ref.watch(playBackModel);
    final sessionInfo = ref.watch(sessionInfoProvider);
    final backend = ref.read(videoPlayerProvider.select((value) => value.backend));
    final playbackState = ref.watch(videoPlayerProvider.select((value) => value.lastState));
    final transcode = sessionInfo.transCodeInfo;
    final url = playbackModel?.media?.url;

    return LookDialog(
      constraints: const BoxConstraints(maxWidth: 520),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LookPanelHeader(
            title: localized.playerPlaybackInformation,
            close: const LookCloseButton(),
            padding: LookPanelHeader.defaultPadding.copyWith(top: 8),
          ),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.only(bottom: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _Section(
                    localized.playerInfoPlayer,
                    rows: [
                      (localized.playerInfoBackend, Text(backend?.label(context) ?? localized.unknown)),
                      (
                        localized.playerInfoStreamUrl,
                        Row(
                          children: [
                            // Blurred: it carries the account's token.
                            Expanded(
                              child: ImageFiltered(
                                imageFilter: ImageFilter.blur(sigmaX: 3.0, sigmaY: 3.0),
                                child: Text(
                                  url ?? localized.playerInfoNoUrl,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                            if (url != null)
                              LookIconButton(
                                tooltip: localized.playerInfoCopyUrl,
                                size: 36,
                                iconSize: 18,
                                onTap: () =>
                                    context.copyToClipboard(url, customMessage: localized.copiedStreamUrlContainsToken),
                                icon: const Icon(IconsaxPlusLinear.copy),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  if (playbackState != null) _PlayerInformation(state: playbackState),
                  _Section(
                    localized.playerInfoPlayback,
                    rows: [
                      (
                        localized.playerInfoType,
                        Text(
                          playbackModel.labelWhileCasting(context, ref.read(videoPlayerProvider).castTranscoding) ?? '',
                        ),
                      ),
                      (localized.playerInfoResolution, Text(playbackModel?.item.streamModel?.resolutionText ?? '')),
                      (
                        localized.playerInfoContainer,
                        Text(playbackModel?.playbackInfo?.mediaSources?.firstOrNull?.container ?? ''),
                      ),
                    ],
                  ),
                  if (transcode != null)
                    _Section(
                      localized.playerInfoTranscoding,
                      rows: [
                        if (transcode.transcodeReasons?.isNotEmpty == true)
                          (localized.playerInfoReason, Text(transcode.transcodeReasons.toString())),
                        if (transcode.completionPercentage != null)
                          (
                            localized.playerInfoProgress,
                            Text('${transcode.completionPercentage!.toStringAsFixed(2)} %'),
                          ),
                        if (transcode.container != null)
                          (localized.playerInfoContainer, Text(transcode.container.toString())),
                      ],
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PlayerInformation extends StatelessWidget {
  const _PlayerInformation({required this.state});

  final PlayerState state;

  @override
  Widget build(BuildContext context) {
    final localized = context.localized;
    String yesNo(AppLocalizations l, bool value) => value ? l.playerInfoYes : l.playerInfoNo;
    return _Section(
      localized.playerInfoState,
      rows: [
        (localized.playerInfoPlaying, Text(yesNo(localized, state.playing))),
        (localized.playerInfoBuffering, Text(yesNo(localized, state.buffering))),
        (localized.playerInfoDuration, Text(state.duration.humanize ?? '')),
        (localized.playerInfoRate, Text('${state.rate}×')),
        (localized.playerVolume, Text(state.volume.toStringAsFixed(0))),
      ],
    );
  }
}

/// A heading and its rows: the name quiet in a column of its own, the value
/// beside it.
class _Section extends StatelessWidget {
  const _Section(this.title, {required this.rows});

  final String title;
  final List<(String, Widget)> rows;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final quiet = theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LookSectionLabel(title, padding: const EdgeInsets.fromLTRB(24, 12, 24, 4)),
        for (final (label, value) in rows)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 3),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                SizedBox(width: 140, child: Text(label, style: quiet)),
                Expanded(
                  child: DefaultTextStyle.merge(style: theme.textTheme.bodyMedium, child: value),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
