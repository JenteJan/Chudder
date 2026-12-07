import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/screens/video_player/components/player_option_glyphs.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/look_action_row.dart';
import 'package:chudder/widgets/shared/look_section_label.dart';
import 'package:chudder/wrappers/players/mpv_sound.dart';

/// The sound settings under the audio tracks in the player's audio picker:
/// night mode and dialogue boost, on the film at once. Shown while mpv plays
/// a film ([SoundNow.abilities] set); a control that can do nothing to the
/// track - passed through to the receiver, or nothing in this device's
/// player that can - stays in sight, greyed, saying why.
class SoundControls extends ConsumerWidget {
  const SoundControls({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ValueListenableBuilder(
      valueListenable: SoundNow.abilities,
      builder: (context, abilities, _) {
        if (abilities == null) return const SizedBox.shrink();
        final localized = context.localized;
        final settings = ref.watch(videoPlayerSettingsProvider);
        final notifier = ref.read(videoPlayerSettingsProvider.notifier);
        final why = abilities.passedThrough ? localized.soundPassedThrough : localized.soundNotForTrack;
        final nightWorks = abilities.nightMode != NightModeWay.none;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Divider(height: 16, indent: 16, endIndent: 16),
            LookSectionLabel(localized.soundSectionTitle),
            LookActionRow(
              key: const Key('sound-night-mode'),
              leading: const PlayerOptionGlyph(PlayerOptionIcon.nightMode),
              title: localized.nightModeTitle,
              subtitle: switch (abilities.nightMode) {
                NightModeWay.none => why,
                NightModeWay.dolbyDrc => localized.nightModeDolbyOnly,
                NightModeWay.compressor => null,
              },
              onTap: nightWorks ? () => notifier.setNightMode(!settings.nightMode) : null,
              trailing: Switch(
                value: settings.nightMode,
                onChanged: nightWorks ? notifier.setNightMode : null,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ),
            LookActionRow(
              key: const Key('sound-dialogue-boost'),
              leading: const PlayerOptionGlyph(PlayerOptionIcon.dialogue),
              title: localized.dialogueBoostTitle,
              subtitle: abilities.dialogueBoost ? null : why,
              value: settings.dialogueBoost.label(context),
              // A press steps along: off, low, high, off.
              onTap: abilities.dialogueBoost ? () => notifier.setDialogueBoost(settings.dialogueBoost.next) : null,
            ),
          ],
        );
      },
    );
  }
}
