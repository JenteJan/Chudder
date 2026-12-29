import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/screens/settings/player_settings_page.dart';
import 'package:chudder/screens/settings/settings_scaffold.dart';
import 'package:chudder/wrappers/players/mpv_sound.dart';

/// Every row of the player's settings on one page, for tests of the rows
/// themselves; the app has them on a page per subject.
class AllPlayerSettings extends ConsumerWidget {
  const AllPlayerSettings({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => ValueListenableBuilder(
    valueListenable: MpvAudioFilters.probed,
    builder: (context, _, _) => SettingsScaffold(
      label: 'Player',
      items: [for (final category in buildPlayerSettingsCategories(context, ref)) ...category.items],
    ),
  );
}
