import 'package:flutter/material.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/models/settings/arrangement.dart';
import 'package:chudder/providers/arguments_provider.dart';
import 'package:chudder/providers/arrangement_provider.dart';
import 'package:chudder/providers/views_provider.dart';
import 'package:chudder/screens/arrange/arranged.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/ensure_visible.dart';
import 'package:chudder/widgets/shared/enum_selection.dart';
import 'package:chudder/widgets/shared/item_actions.dart';
import 'package:chudder/widgets/shared/look_icon_button.dart';

/// The rows Home, or a library's page, has something to show for, in order: a step up or down is
/// past those, not past one nobody sees.
class HomeRowsDrawn extends InheritedWidget {
  const HomeRowsDrawn({required this.keys, this.library, required super.child, super.key});

  final List<String> keys;

  /// The library whose page this is, where it is not Home.
  final LibraryKey? library;

  static HomeRowsDrawn? of(BuildContext context) => context.getInheritedWidgetOfExactType<HomeRowsDrawn>();

  @override
  bool updateShouldNotify(HomeRowsDrawn oldWidget) =>
      oldWidget.library != library || !listEquals(oldWidget.keys, keys);
}

/// The row on Home, or on a library's page, everything under here is in.
class HomeRowScope extends InheritedWidget {
  const HomeRowScope({required this.rowKey, required super.child, super.key});

  final String rowKey;

  static String? of(BuildContext context) => context.getInheritedWidgetOfExactType<HomeRowScope>()?.rowKey;

  @override
  bool updateShouldNotify(HomeRowScope oldWidget) => oldWidget.rowKey != rowKey;
}

/// At the end of a row's title on Home: move it, take it off, arrange all of
/// it. Not for a remote, which would have a stop more on every row it goes
/// past: that has the same in the menu of the row's cards.
class HomeRowMenu extends ConsumerWidget {
  const HomeRowMenu(this.rowKey, {super.key});

  final String rowKey;

  static const double _size = 36;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Its room stays, so nothing moves when the mouse is picked up.
    if (AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad) return const SizedBox.square(dimension: _size);
    final name = placedLook(context, ref.read, rowKey)?.name ?? '';
    return LookIconButton(
      icon: const Icon(IconsaxPlusLinear.more),
      role: LookRole.plain,
      size: _size,
      tooltip: context.localized.arrangeRowOptions(name),
      onTap: () => showHomeRowMenu(context, rowKey),
    );
  }
}

/// [HomeRowMenu]'s menu, from anywhere in the row.
void showHomeRowMenu(BuildContext context, String rowKey) {
  final read = ProviderScope.containerOf(context, listen: false).read;
  final name = placedLook(context, read, rowKey)?.name ?? '';
  final l10n = context.localized;
  final page = HomeRowsDrawn.of(context);
  final library = page?.library;
  final drawn = page?.keys ?? const [];
  final at = drawn.indexOf(rowKey);

  void step(int by) {
    if (library != null) {
      final places = read(libraryRowsProvider(library));
      read(arrangementProvider).setLibrary(library, places.beside(rowKey, drawn[at + by], after: by > 0));
    } else {
      final television = read(televisionProvider);
      final places = read(homeArrangementProvider(television));
      read(arrangementProvider).setHome(places.beside(rowKey, drawn[at + by], after: by > 0), television: television);
    }
    // The page stays with the row that was moved.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (context.mounted) context.ensureVisible();
    });
  }

  showItemActions(
    context,
    [
      if (at > 0)
        ItemActionButton(
          icon: const Icon(IconsaxPlusLinear.arrow_up_1),
          label: Text(l10n.arrangeMoveUp),
          action: () => step(-1),
        ),
      if (at >= 0 && at < drawn.length - 1)
        ItemActionButton(
          icon: const Icon(IconsaxPlusLinear.arrow_down),
          label: Text(l10n.arrangeMoveDown),
          action: () => step(1),
        ),
      ItemActionButton(
        icon: const Icon(IconsaxPlusLinear.minus_cirlce),
        label: Text(library == null ? l10n.arrangeOffHome : l10n.arrangeOffPage),
        action: () =>
            library == null ? putOnHome(context, rowKey, false) : putOnLibrary(context, library, rowKey, false),
      ),
      if (rowKey.startsWith(HomeRowKeys.label)) editLabelAction(context, read, rowKey),
      ItemActionDivider(),
      library == null ? arrangeAction(context) : arrangeLibraryAction(context, library.id),
    ],
    useIcons: true,
    title: name,
  );
}
